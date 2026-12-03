package api

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/mdobindustry/dotapp/backend/internal/auth"
	"github.com/mdobindustry/dotapp/backend/internal/config"
	"github.com/mdobindustry/dotapp/backend/internal/db"
	"github.com/mdobindustry/dotapp/backend/internal/devicekey"
	"github.com/mdobindustry/dotapp/backend/internal/notify"
	"github.com/mdobindustry/dotapp/backend/internal/realtime"
)

// ----- test harness -----

type env struct {
	t    *testing.T
	ts   *httptest.Server
	mail *notify.Memory
	sms  *notify.Memory
	srv  *Server
}

func newEnv(t *testing.T) *env {
	t.Helper()
	admin := os.Getenv("MDOB_TEST_DATABASE_URL")
	if admin == "" {
		admin = "postgres://mdob:mdob@localhost:5432/postgres?sslmode=disable"
	}
	ctx := context.Background()
	conn, err := pgx.Connect(ctx, admin)
	if err != nil {
		t.Skipf("PostgreSQL not available (%v); set MDOB_TEST_DATABASE_URL", err)
	}
	name := fmt.Sprintf("mdob_test_%d", time.Now().UnixNano())
	if _, err := conn.Exec(ctx, "CREATE DATABASE "+name); err != nil {
		t.Fatal(err)
	}
	cfgURL := strings.Replace(admin, "/postgres?", "/"+name+"?", 1)
	pool, err := pgxpool.New(ctx, cfgURL)
	if err != nil {
		t.Fatal(err)
	}
	if err := db.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		pool.Close()
		_, _ = conn.Exec(ctx, "DROP DATABASE "+name+" WITH (FORCE)")
		conn.Close(ctx)
	})
	cfg := config.Config{OTPSecret: "test-secret-0123456789", RefreshTokenTTL: time.Hour,
		TURNSecret: "turnsecret", TURNURLs: []string{"turn:turn.example.com:3478"}, STUNURLs: []string{"stun:stun.example.com:3478"}}
	e := &env{t: t, mail: notify.NewMemory(), sms: notify.NewMemory()}
	e.srv = New(Deps{Config: cfg, DB: pool, Tokens: auth.NewEphemeralIssuer(time.Minute), Hub: realtime.NewHub(), Email: e.mail, SMS: e.sms})
	e.ts = httptest.NewServer(e.srv.Router())
	t.Cleanup(e.ts.Close)
	return e
}

type device struct {
	key      *ecdsa.PrivateKey
	spki     []byte
	token    string
	refresh  string
	userID   string
	deviceID string
}

func newDevice(t *testing.T) *device {
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	spki, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	return &device{key: k, spki: spki}
}

func (d *device) sign(msg []byte) string {
	h := sha256.Sum256(msg)
	s, _ := ecdsa.SignASN1(rand.Reader, d.key, h[:])
	return base64.StdEncoding.EncodeToString(s)
}

func (e *env) call(method, path, token string, body any, wantStatus int) map[string]any {
	e.t.Helper()
	var rdr *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rdr = bytes.NewReader(b)
	} else {
		rdr = bytes.NewReader(nil)
	}
	req, _ := http.NewRequest(method, e.ts.URL+path, rdr)
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	defer resp.Body.Close()
	out := map[string]any{}
	_ = json.NewDecoder(resp.Body).Decode(&out)
	if resp.StatusCode != wantStatus {
		e.t.Fatalf("%s %s: status %d, want %d, body %v", method, path, resp.StatusCode, wantStatus, out)
	}
	return out
}

// signIn performs the full email OTP flow and registers the device.
func (e *env) signIn(d *device, email, name string) {
	e.t.Helper()
	r := e.call("POST", "/v1/auth/otp/request", "", map[string]any{"channel": "email", "destination": email}, 200)
	cid := r["challenge_id"].(string)
	code := e.mail.Last[strings.ToLower(email)]
	r = e.call("POST", "/v1/auth/otp/verify", "", map[string]any{
		"challenge_id": cid, "code": code,
		"device":    map[string]any{"name": name, "platform": "android", "model": "Pixel", "os_version": "15", "app_version": "0.1.0", "public_key": base64.StdEncoding.EncodeToString(d.spki)},
		"key_proof": d.sign(devicekey.RegisterMessage(cid)),
	}, 200)
	d.token, d.refresh = r["access_token"].(string), r["refresh_token"].(string)
	d.userID, d.deviceID = r["user_id"].(string), r["device_id"].(string)
}

// pair runs QR pairing: remote creates, controller claims, remote approves.
func (e *env) pair(controller, remote *device) string {
	e.t.Helper()
	p := e.call("POST", "/v1/pairings", remote.token, nil, 201)
	id := p["pairing_id"].(string)
	c := e.call("POST", "/v1/pairings/claim", controller.token, map[string]any{"pairing_id": id, "secret": p["secret"]}, 200)
	// Both sides compute the same SAS from the exchanged keys.
	rp, _ := base64.StdEncoding.DecodeString(c["remote"].(map[string]any)["public_key"].(string))
	if devicekey.SAS(rp, controller.spki, id) != devicekey.SAS(remote.spki, controller.spki, id) {
		e.t.Fatal("SAS mismatch")
	}
	a := e.call("POST", "/v1/pairings/"+id+"/approve", remote.token,
		map[string]any{"signature": remote.sign(devicekey.PairApproveMessage(id, controller.deviceID))}, 200)
	return a["grant_id"].(string)
}

// ----- tests -----

func TestOTPSignInAndRefreshRotation(t *testing.T) {
	e := newEnv(t)
	d := newDevice(t)
	e.signIn(d, "Owner@Example.com", "My Phone")

	me := e.call("GET", "/v1/me", d.token, nil, 200)
	if me["email"] != "owner@example.com" {
		t.Fatalf("email not normalized: %v", me["email"])
	}

	ts := strconv.FormatInt(time.Now().Unix(), 10)
	r := e.call("POST", "/v1/auth/refresh", "", map[string]any{"device_id": d.deviceID, "refresh_token": d.refresh,
		"timestamp": ts, "signature": d.sign(devicekey.RefreshMessage(d.refresh, ts))}, 200)
	newRefresh := r["refresh_token"].(string)

	// Wrong device key cannot refresh.
	other := newDevice(t)
	e.call("POST", "/v1/auth/refresh", "", map[string]any{"device_id": d.deviceID, "refresh_token": newRefresh,
		"timestamp": ts, "signature": other.sign(devicekey.RefreshMessage(newRefresh, ts))}, 401)

	// Reusing the old (rotated) token revokes the whole family.
	e.call("POST", "/v1/auth/refresh", "", map[string]any{"device_id": d.deviceID, "refresh_token": d.refresh,
		"timestamp": ts, "signature": d.sign(devicekey.RefreshMessage(d.refresh, ts))}, 401)
	e.call("POST", "/v1/auth/refresh", "", map[string]any{"device_id": d.deviceID, "refresh_token": newRefresh,
		"timestamp": ts, "signature": d.sign(devicekey.RefreshMessage(newRefresh, ts))}, 401)
}

func TestOTPWrongCodeLocksAfterAttempts(t *testing.T) {
	e := newEnv(t)
	d := newDevice(t)
	r := e.call("POST", "/v1/auth/otp/request", "", map[string]any{"channel": "phone", "destination": "+92 300 1234567"}, 200)
	cid := r["challenge_id"].(string)
	good := e.sms.Last["+923001234567"]
	if good == "" {
		t.Fatal("SMS code not sent to normalized number")
	}
	body := func(code string) map[string]any {
		return map[string]any{"challenge_id": cid, "code": code,
			"device":    map[string]any{"name": "P", "platform": "android", "public_key": base64.StdEncoding.EncodeToString(d.spki)},
			"key_proof": d.sign(devicekey.RegisterMessage(cid))}
	}
	for i := 0; i < otpMaxAttempts; i++ {
		e.call("POST", "/v1/auth/otp/verify", "", body("000000x"), 400)
	}
	e.call("POST", "/v1/auth/otp/verify", "", body(good), 400) // locked even with the right code
}

func TestOTPRejectsBadInputAndKeyProof(t *testing.T) {
	e := newEnv(t)
	e.call("POST", "/v1/auth/otp/request", "", map[string]any{"channel": "email", "destination": "not-an-email"}, 400)
	e.call("POST", "/v1/auth/otp/request", "", map[string]any{"channel": "phone", "destination": "03001234567"}, 400)
	d, other := newDevice(t), newDevice(t)
	r := e.call("POST", "/v1/auth/otp/request", "", map[string]any{"channel": "email", "destination": "a@b.co"}, 200)
	cid := r["challenge_id"].(string)
	e.call("POST", "/v1/auth/otp/verify", "", map[string]any{"challenge_id": cid, "code": e.mail.Last["a@b.co"],
		"device":    map[string]any{"name": "P", "platform": "android", "public_key": base64.StdEncoding.EncodeToString(d.spki)},
		"key_proof": other.sign(devicekey.RegisterMessage(cid))}, 400)
}

func TestPairingSessionAndSignalingFlow(t *testing.T) {
	e := newEnv(t)
	ctrl, remote := newDevice(t), newDevice(t)
	e.signIn(ctrl, "owner@example.com", "Controller")
	e.signIn(remote, "owner@example.com", "Remote")

	// Remote listens for realtime events.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	wsURL := "ws" + strings.TrimPrefix(e.ts.URL, "http") + "/v1/ws"
	rws, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: http.Header{"Authorization": {"Bearer " + remote.token}}})
	if err != nil {
		t.Fatal(err)
	}
	defer rws.CloseNow()
	cws, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{Subprotocols: []string{"bearer." + ctrl.token}})
	if err != nil {
		t.Fatal(err)
	}
	defer cws.CloseNow()
	read := func(c *websocket.Conn, want string) realtime.Envelope {
		t.Helper()
		for {
			_, b, err := c.Read(ctx)
			if err != nil {
				t.Fatalf("waiting for %s: %v", want, err)
			}
			var env realtime.Envelope
			_ = json.Unmarshal(b, &env)
			if env.Type == want {
				return env
			}
		}
	}

	// No session before pairing.
	e.call("POST", "/v1/sessions", ctrl.token, map[string]any{"remote_device_id": remote.deviceID}, 403)

	grant := e.pair(ctrl, remote)
	read(rws, "pairing.claimed")
	read(cws, "pairing.approved")

	devs := e.call("GET", "/v1/devices", ctrl.token, nil, 200)["devices"].([]any)
	found := false
	for _, x := range devs {
		m := x.(map[string]any)
		if m["id"] == remote.deviceID && m["control_grant_id"] == grant && m["online"] == true {
			found = true
		}
	}
	if !found {
		t.Fatalf("remote not listed as controllable+online: %v", devs)
	}

	s := e.call("POST", "/v1/sessions", ctrl.token, map[string]any{"remote_device_id": remote.deviceID}, 201)
	sid := s["session_id"].(string)
	if s["remote_online"] != true {
		t.Fatal("remote should be online")
	}
	read(rws, "session.requested")

	// Signaling is refused before acceptance.
	_ = cws.Write(ctx, websocket.MessageText, []byte(`{"type":"signal","session_id":"`+sid+`","data":{"sdp":"x"}}`))
	read(cws, "error")

	// The controller cannot accept on the remote's behalf; a forged signature fails.
	e.call("POST", "/v1/sessions/"+sid+"/accept", ctrl.token, map[string]any{"signature": ctrl.sign(devicekey.SessionAcceptMessage(sid))}, 404)
	e.call("POST", "/v1/sessions/"+sid+"/accept", remote.token, map[string]any{"signature": ctrl.sign(devicekey.SessionAcceptMessage(sid))}, 400)
	e.call("POST", "/v1/sessions/"+sid+"/accept", remote.token, map[string]any{"signature": remote.sign(devicekey.SessionAcceptMessage(sid))}, 200)
	read(cws, "session.accepted")

	_ = cws.Write(ctx, websocket.MessageText, []byte(`{"type":"signal","session_id":"`+sid+`","data":{"sdp":"offer"}}`))
	got := read(rws, "signal")
	if got.From != ctrl.deviceID || !strings.Contains(string(got.Data), "offer") {
		t.Fatalf("bad relay: %+v", got)
	}

	ice := e.call("GET", "/v1/ice-servers", ctrl.token, nil, 200)["ice_servers"].([]any)
	if len(ice) != 2 {
		t.Fatalf("expected STUN+TURN, got %v", ice)
	}

	// Remote revokes trust: session ends, controller is told, new sessions are refused.
	e.call("DELETE", "/v1/trust/"+grant, remote.token, nil, 204)
	ended := read(cws, "session.ended")
	if ended.SessionID != sid {
		t.Fatal("wrong session ended")
	}
	read(cws, "trust.revoked")
	e.call("POST", "/v1/sessions", ctrl.token, map[string]any{"remote_device_id": remote.deviceID}, 403)

	hist := e.call("GET", "/v1/sessions", remote.token, nil, 200)["sessions"].([]any)
	if len(hist) != 1 || hist[0].(map[string]any)["end_reason"] != "access_revoked" {
		t.Fatalf("history: %v", hist)
	}
	audit := e.call("GET", "/v1/audit", remote.token, nil, 200)["events"].([]any)
	if len(audit) < 5 {
		t.Fatalf("audit log too short: %d", len(audit))
	}
}

func TestPINPairingRejectAndLimits(t *testing.T) {
	e := newEnv(t)
	ctrl, remote, stranger := newDevice(t), newDevice(t), newDevice(t)
	e.signIn(ctrl, "a@example.com", "C")
	e.signIn(remote, "a@example.com", "R")
	e.signIn(stranger, "x@example.com", "S")

	p := e.call("POST", "/v1/pairings", remote.token, nil, 201)
	id := p["pairing_id"].(string)
	e.call("POST", "/v1/pairings/claim", remote.token, map[string]any{"pin": p["pin"]}, 400) // self
	e.call("POST", "/v1/pairings/claim", ctrl.token, map[string]any{"pin": "00000000"}, 404)
	e.call("POST", "/v1/pairings/claim", ctrl.token, map[string]any{"pin": p["pin"]}, 200)
	e.call("POST", "/v1/pairings/claim", stranger.token, map[string]any{"pin": p["pin"]}, 404) // single use
	// Only the remote may approve, and only with its own key.
	e.call("POST", "/v1/pairings/"+id+"/approve", ctrl.token, map[string]any{"signature": ctrl.sign(devicekey.PairApproveMessage(id, ctrl.deviceID))}, 404)
	e.call("GET", "/v1/pairings/"+id, stranger.token, nil, 404)
	e.call("POST", "/v1/pairings/"+id+"/reject", remote.token, nil, 200)
	e.call("POST", "/v1/pairings/"+id+"/approve", remote.token, map[string]any{"signature": remote.sign(devicekey.PairApproveMessage(id, ctrl.deviceID))}, 404)
	if len(e.call("GET", "/v1/trust", remote.token, nil, 200)["grants"].([]any)) != 0 {
		t.Fatal("rejected pairing created a grant")
	}

	// Wrong QR secret burns attempts and then expires the pairing.
	p = e.call("POST", "/v1/pairings", remote.token, nil, 201)
	for i := 0; i < pairingMaxAttempts; i++ {
		e.call("POST", "/v1/pairings/claim", stranger.token, map[string]any{"pairing_id": p["pairing_id"], "secret": "wrong"}, 404)
	}
	e.call("POST", "/v1/pairings/claim", ctrl.token, map[string]any{"pairing_id": p["pairing_id"], "secret": p["secret"]}, 404)
}

func TestRemovedDeviceLosesAccess(t *testing.T) {
	e := newEnv(t)
	a, b := newDevice(t), newDevice(t)
	e.signIn(a, "o@example.com", "A")
	e.signIn(b, "o@example.com", "B")
	e.pair(a, b)
	e.call("DELETE", "/v1/devices/"+b.deviceID, a.token, nil, 204)
	e.call("GET", "/v1/me", b.token, nil, 401)
	if len(e.call("GET", "/v1/trust", a.token, nil, 200)["grants"].([]any)) != 0 {
		t.Fatal("grant survived device removal")
	}
	// Cannot remove another account's device.
	c := newDevice(t)
	e.signIn(c, "other@example.com", "C")
	e.call("DELETE", "/v1/devices/"+a.deviceID, c.token, nil, 404)
}
