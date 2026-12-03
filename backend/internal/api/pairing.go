package api

import (
	"encoding/base64"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"github.com/mdobindustry/dotapp/backend/internal/auth"
	"github.com/mdobindustry/dotapp/backend/internal/devicekey"
	"github.com/mdobindustry/dotapp/backend/internal/realtime"
)

const (
	pairingTTL         = 5 * time.Minute
	pairingMaxAttempts = 5
	pinLength          = 8
)

type peerView struct {
	DeviceID  string `json:"device_id"`
	Name      string `json:"name"`
	Platform  string `json:"platform"`
	Model     string `json:"model"`
	PublicKey string `json:"public_key"`
	OwnerName string `json:"owner_name"`
}

func (s *Server) loadPeer(r *http.Request, deviceID string) (*peerView, error) {
	var p peerView
	var pub []byte
	err := s.db.QueryRow(r.Context(), `SELECT d.id, d.name, d.platform, d.model, d.public_key,
		COALESCE(NULLIF(u.display_name,''), '')
		FROM devices d JOIN users u ON u.id=d.user_id WHERE d.id=$1`, deviceID).
		Scan(&p.DeviceID, &p.Name, &p.Platform, &p.Model, &pub, &p.OwnerName)
	if err != nil {
		return nil, err
	}
	p.PublicKey = base64.StdEncoding.EncodeToString(pub)
	return &p, nil
}

// POST /v1/pairings — called on the device that will be controlled (Remote).
// Returns a one-time QR payload and an 8-digit PIN, valid for 5 minutes.
func (s *Server) handleCreatePairing(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	ctx := r.Context()
	// Only one open pairing per device.
	_, _ = s.db.Exec(ctx, `UPDATE pairing_requests SET status='expired' WHERE remote_device_id=$1 AND status IN ('pending','claimed')`, p.DeviceID)

	secret := auth.RandomToken(24)
	expires := s.now().Add(pairingTTL)
	var id, pin string
	for attempt := 0; ; attempt++ {
		pin = auth.RandomDigits(pinLength)
		err := s.db.QueryRow(ctx, `INSERT INTO pairing_requests(remote_device_id, secret_hash, pin_hash, expires_at)
			VALUES ($1,$2,$3,$4) RETURNING id`, p.DeviceID, auth.SHA256(secret), s.hasher.Hash("pin", pin), expires).Scan(&id)
		if err == nil {
			break
		}
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" && attempt < 5 {
			continue // PIN collision, pick another
		}
		s.internal(w, err)
		return
	}
	var pub []byte
	_ = s.db.QueryRow(ctx, `SELECT public_key FROM devices WHERE id=$1`, p.DeviceID).Scan(&pub)
	q := url.Values{}
	q.Set("id", id)
	q.Set("s", secret)
	q.Set("fp", devicekey.Fingerprint(pub))
	s.audit(ctx, &p.UserID, &p.DeviceID, "pairing.created", map[string]any{"pairing_id": id}, clientIP(r))
	writeJSON(w, http.StatusCreated, map[string]any{
		"pairing_id": id,
		"secret":     secret,
		"pin":        pin,
		"expires_at": expires,
		"qr_payload": "mdob://pair?" + q.Encode(),
	})
}

// POST /v1/pairings/claim — called on the Controller after scanning the QR or typing the PIN.
func (s *Server) handleClaimPairing(w http.ResponseWriter, r *http.Request) {
	var req struct {
		PairingID string `json:"pairing_id"`
		Secret    string `json:"secret"`
		PIN       string `json:"pin"`
	}
	if !decode(w, r, &req) {
		return
	}
	p := who(r)
	ctx := r.Context()
	if !s.pinIP.Allow(clientIP(r)) || !s.pinIP.Allow("dev:"+p.DeviceID) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many pairing attempts, try again later")
		return
	}
	notFound := func() { writeErr(w, http.StatusNotFound, "invalid_pairing", "pairing code is invalid or expired") }

	var id, remote, status string
	var secretHash []byte
	var attempts int
	var expires time.Time
	var err error
	pin := strings.ReplaceAll(strings.TrimSpace(req.PIN), " ", "")
	switch {
	case req.PairingID != "" && req.Secret != "":
		err = s.db.QueryRow(ctx, `SELECT id, remote_device_id, status, secret_hash, claim_attempts, expires_at
			FROM pairing_requests WHERE id=$1`, req.PairingID).Scan(&id, &remote, &status, &secretHash, &attempts, &expires)
		if err == nil && !equalHash(auth.SHA256(req.Secret), secretHash) {
			_, _ = s.db.Exec(ctx, `UPDATE pairing_requests SET claim_attempts=claim_attempts+1,
				status=CASE WHEN claim_attempts+1 >= $2 THEN 'expired' ELSE status END WHERE id=$1`, id, pairingMaxAttempts)
			err = errors.New("bad secret")
		}
	case len(pin) == pinLength:
		err = s.db.QueryRow(ctx, `SELECT id, remote_device_id, status, secret_hash, claim_attempts, expires_at
			FROM pairing_requests WHERE pin_hash=$1`, s.hasher.Hash("pin", pin)).Scan(&id, &remote, &status, &secretHash, &attempts, &expires)
	default:
		writeErr(w, http.StatusBadRequest, "bad_request", "provide pairing_id+secret (QR) or an 8-digit pin")
		return
	}
	if err != nil || status != "pending" || s.now().After(expires) || attempts >= pairingMaxAttempts {
		notFound()
		return
	}
	if remote == p.DeviceID {
		writeErr(w, http.StatusBadRequest, "self_pairing", "a device cannot pair with itself")
		return
	}
	tag, err := s.db.Exec(ctx, `UPDATE pairing_requests SET status='claimed', controller_device_id=$2
		WHERE id=$1 AND status='pending'`, id, p.DeviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	if tag.RowsAffected() == 0 {
		notFound()
		return
	}
	controller, err := s.loadPeer(r, p.DeviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	remotePeer, err := s.loadPeer(r, remote)
	if err != nil {
		s.internal(w, err)
		return
	}
	s.hub.Send(remote, realtime.Envelope{Type: "pairing.claimed", Data: mustJSON(map[string]any{
		"pairing_id": id, "controller": controller,
	})})
	s.audit(ctx, &p.UserID, &p.DeviceID, "pairing.claimed", map[string]any{"pairing_id": id, "remote_device_id": remote}, clientIP(r))
	// The SAS is NOT returned: each device computes it locally from the two public keys.
	writeJSON(w, http.StatusOK, map[string]any{"pairing_id": id, "status": "claimed", "remote": remotePeer})
}

func equalHash(a, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	var v byte
	for i := range a {
		v |= a[i] ^ b[i]
	}
	return v == 0
}

// GET /v1/pairings/{id} — status for either party (used for polling when offline).
func (s *Server) handleGetPairing(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	id := chi.URLParam(r, "id")
	var remote, status string
	var controller *string
	var expires time.Time
	err := s.db.QueryRow(r.Context(), `SELECT remote_device_id, controller_device_id, status, expires_at
		FROM pairing_requests WHERE id=$1 AND (remote_device_id=$2 OR controller_device_id=$2)`, id, p.DeviceID).
		Scan(&remote, &controller, &status, &expires)
	if err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "pairing not found")
		return
	}
	if status == "pending" && s.now().After(expires) {
		status = "expired"
	}
	resp := map[string]any{"pairing_id": id, "status": status, "expires_at": expires}
	if controller != nil {
		if remote == p.DeviceID {
			resp["controller"], _ = s.loadPeer(r, *controller)
		} else {
			resp["remote"], _ = s.loadPeer(r, remote)
		}
	}
	if status == "approved" && controller != nil {
		var gid string
		if s.db.QueryRow(r.Context(), `SELECT id FROM trust_grants WHERE controller_device_id=$1 AND remote_device_id=$2 AND revoked_at IS NULL`,
			*controller, remote).Scan(&gid) == nil {
			resp["grant_id"] = gid
		}
	}
	writeJSON(w, http.StatusOK, resp)
}

// POST /v1/pairings/{id}/approve — the Remote's owner approves after comparing the SAS.
// The approval is signed by the Remote's hardware key.
func (s *Server) handleApprovePairing(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Signature string `json:"signature"`
	}
	if !decode(w, r, &req) {
		return
	}
	p := who(r)
	id := chi.URLParam(r, "id")
	ctx := r.Context()
	var controller *string
	var status string
	var expires time.Time
	var pub []byte
	err := s.db.QueryRow(ctx, `SELECT pr.controller_device_id, pr.status, pr.expires_at, d.public_key
		FROM pairing_requests pr JOIN devices d ON d.id=pr.remote_device_id
		WHERE pr.id=$1 AND pr.remote_device_id=$2`, id, p.DeviceID).Scan(&controller, &status, &expires, &pub)
	if err != nil || controller == nil || status != "claimed" {
		writeErr(w, http.StatusNotFound, "not_found", "no pairing waiting for approval")
		return
	}
	// Allow a short grace period after expiry for the human to compare codes.
	if s.now().After(expires.Add(5 * time.Minute)) {
		writeErr(w, http.StatusGone, "expired", "pairing expired, start again")
		return
	}
	sig, err := base64.StdEncoding.DecodeString(req.Signature)
	if err != nil || devicekey.Verify(pub, devicekey.PairApproveMessage(id, *controller), sig) != nil {
		writeErr(w, http.StatusBadRequest, "invalid_signature", "approval signature invalid")
		return
	}
	tx, err := s.db.Begin(ctx)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	tag, err := tx.Exec(ctx, `UPDATE pairing_requests SET status='approved', decided_at=now() WHERE id=$1 AND status='claimed'`, id)
	if err != nil || tag.RowsAffected() == 0 {
		writeErr(w, http.StatusConflict, "conflict", "pairing already decided")
		return
	}
	var grantID string
	err = tx.QueryRow(ctx, `SELECT id FROM trust_grants WHERE controller_device_id=$1 AND remote_device_id=$2 AND revoked_at IS NULL`,
		*controller, p.DeviceID).Scan(&grantID)
	if isNoRows(err) {
		err = tx.QueryRow(ctx, `INSERT INTO trust_grants(controller_device_id, remote_device_id) VALUES ($1,$2) RETURNING id`,
			*controller, p.DeviceID).Scan(&grantID)
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	if err := tx.Commit(ctx); err != nil {
		s.internal(w, err)
		return
	}
	s.hub.Send(*controller, realtime.Envelope{Type: "pairing.approved", Data: mustJSON(map[string]any{
		"pairing_id": id, "grant_id": grantID, "remote_device_id": p.DeviceID,
	})})
	s.audit(ctx, &p.UserID, &p.DeviceID, "pairing.approved", map[string]any{
		"pairing_id": id, "controller_device_id": *controller, "grant_id": grantID,
	}, clientIP(r))
	writeJSON(w, http.StatusOK, map[string]any{"pairing_id": id, "status": "approved", "grant_id": grantID})
}

// POST /v1/pairings/{id}/reject
func (s *Server) handleRejectPairing(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	id := chi.URLParam(r, "id")
	var controller *string
	err := s.db.QueryRow(r.Context(), `UPDATE pairing_requests SET status='rejected', decided_at=now()
		WHERE id=$1 AND remote_device_id=$2 AND status IN ('pending','claimed') RETURNING controller_device_id`, id, p.DeviceID).Scan(&controller)
	if err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "no open pairing")
		return
	}
	if controller != nil {
		s.hub.Send(*controller, realtime.Envelope{Type: "pairing.rejected", Data: mustJSON(map[string]any{"pairing_id": id})})
	}
	s.audit(r.Context(), &p.UserID, &p.DeviceID, "pairing.rejected", map[string]any{"pairing_id": id}, clientIP(r))
	writeJSON(w, http.StatusOK, map[string]any{"pairing_id": id, "status": "rejected"})
}

// GET /v1/trust — who can control this device, and which devices this device can control.
func (s *Server) handleListTrust(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	rows, err := s.db.Query(r.Context(), `
		SELECT t.id, t.controller_device_id, t.remote_device_id, t.created_at,
		       c.name, c.platform, rd.name, rd.platform
		FROM trust_grants t
		JOIN devices c ON c.id=t.controller_device_id
		JOIN devices rd ON rd.id=t.remote_device_id
		WHERE t.revoked_at IS NULL AND (t.controller_device_id=$1 OR t.remote_device_id=$1)
		ORDER BY t.created_at DESC`, p.DeviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer rows.Close()
	type grant struct {
		ID                 string    `json:"id"`
		Direction          string    `json:"direction"` // "can_control" | "controlled_by"
		PeerDeviceID       string    `json:"peer_device_id"`
		PeerName           string    `json:"peer_name"`
		PeerPlatform       string    `json:"peer_platform"`
		PeerOnline         bool      `json:"peer_online"`
		CreatedAt          time.Time `json:"created_at"`
	}
	out := []grant{}
	for rows.Next() {
		var g grant
		var cid, rid, cn, cp, rn, rp string
		if err := rows.Scan(&g.ID, &cid, &rid, &g.CreatedAt, &cn, &cp, &rn, &rp); err != nil {
			s.internal(w, err)
			return
		}
		if cid == p.DeviceID {
			g.Direction, g.PeerDeviceID, g.PeerName, g.PeerPlatform = "can_control", rid, rn, rp
		} else {
			g.Direction, g.PeerDeviceID, g.PeerName, g.PeerPlatform = "controlled_by", cid, cn, cp
		}
		g.PeerOnline = s.hub.Online(g.PeerDeviceID)
		out = append(out, g)
	}
	writeJSON(w, http.StatusOK, map[string]any{"grants": out})
}

// DELETE /v1/trust/{id} — either side may revoke at any time; active sessions end immediately.
func (s *Server) handleRevokeTrust(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	id := chi.URLParam(r, "id")
	var exists bool
	_ = s.db.QueryRow(r.Context(), `SELECT EXISTS(SELECT 1 FROM trust_grants WHERE id=$1 AND revoked_at IS NULL
		AND (controller_device_id=$2 OR remote_device_id=$2))`, id, p.DeviceID).Scan(&exists)
	if !exists {
		writeErr(w, http.StatusNotFound, "not_found", "grant not found")
		return
	}
	s.revokeGrantsWhere(r.Context(), `id=$1`, id, p.DeviceID)
	s.audit(r.Context(), &p.UserID, &p.DeviceID, "trust.revoked", map[string]any{"grant_id": id}, clientIP(r))
	w.WriteHeader(http.StatusNoContent)
}
