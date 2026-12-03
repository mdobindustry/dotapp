package api

import (
	"context"
	"crypto/hmac"
	"crypto/sha1" //nolint:gosec // required by the TURN REST API (coturn use-auth-secret)
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/go-chi/chi/v5"

	"github.com/mdobindustry/dotapp/backend/internal/devicekey"
	"github.com/mdobindustry/dotapp/backend/internal/realtime"
)

// A session request the remote has not answered within this window expires.
const sessionRequestTTL = 2 * time.Minute

// POST /v1/sessions — Controller asks to start a session with a trusted Remote.
func (s *Server) handleRequestSession(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RemoteDeviceID string `json:"remote_device_id"`
	}
	if !decode(w, r, &req) {
		return
	}
	p := who(r)
	ctx := r.Context()
	if !s.sessionRq.Allow(p.DeviceID) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many session requests")
		return
	}
	var grantID string
	err := s.db.QueryRow(ctx, `SELECT t.id FROM trust_grants t JOIN devices d ON d.id=t.remote_device_id
		WHERE t.controller_device_id=$1 AND t.remote_device_id=$2 AND t.revoked_at IS NULL AND d.revoked_at IS NULL`,
		p.DeviceID, req.RemoteDeviceID).Scan(&grantID)
	if err != nil {
		writeErr(w, http.StatusForbidden, "not_trusted", "this device is not paired with the remote device")
		return
	}
	// Close stale requests between the same pair.
	_, _ = s.db.Exec(ctx, `UPDATE sessions SET status='expired', ended_at=now(), end_reason='superseded'
		WHERE controller_device_id=$1 AND remote_device_id=$2 AND status='requested'`, p.DeviceID, req.RemoteDeviceID)

	var id string
	if err := s.db.QueryRow(ctx, `INSERT INTO sessions(trust_grant_id, controller_device_id, remote_device_id)
		VALUES ($1,$2,$3) RETURNING id`, grantID, p.DeviceID, req.RemoteDeviceID).Scan(&id); err != nil {
		s.internal(w, err)
		return
	}
	controller, err := s.loadPeer(r, p.DeviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	online := s.hub.Send(req.RemoteDeviceID, realtime.Envelope{Type: "session.requested", SessionID: id,
		Data: mustJSON(map[string]any{"controller": controller})})
	s.audit(ctx, &p.UserID, &p.DeviceID, "session.requested", map[string]any{"session_id": id, "remote_device_id": req.RemoteDeviceID}, clientIP(r))
	writeJSON(w, http.StatusCreated, map[string]any{"session_id": id, "status": "requested", "remote_online": online})
}

type sessionRow struct {
	ControllerID, RemoteID, Status string
	RequestedAt                    time.Time
}

func (s *Server) loadSession(ctx context.Context, id string) (*sessionRow, error) {
	var x sessionRow
	err := s.db.QueryRow(ctx, `SELECT controller_device_id, remote_device_id, status, requested_at FROM sessions WHERE id=$1`, id).
		Scan(&x.ControllerID, &x.RemoteID, &x.Status, &x.RequestedAt)
	return &x, err
}

// POST /v1/sessions/{id}/accept — the Remote's owner approved (signed with the device key).
func (s *Server) handleAcceptSession(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Signature string `json:"signature"`
	}
	if !decode(w, r, &req) {
		return
	}
	p := who(r)
	id := chi.URLParam(r, "id")
	ctx := r.Context()
	x, err := s.loadSession(ctx, id)
	if err != nil || x.RemoteID != p.DeviceID || x.Status != "requested" {
		writeErr(w, http.StatusNotFound, "not_found", "no pending session request")
		return
	}
	if s.now().Sub(x.RequestedAt) > sessionRequestTTL {
		_, _ = s.db.Exec(ctx, `UPDATE sessions SET status='expired', ended_at=now(), end_reason='timeout' WHERE id=$1`, id)
		writeErr(w, http.StatusGone, "expired", "session request expired")
		return
	}
	var pub []byte
	if err := s.db.QueryRow(ctx, `SELECT public_key FROM devices WHERE id=$1`, p.DeviceID).Scan(&pub); err != nil {
		s.internal(w, err)
		return
	}
	sig, err := base64.StdEncoding.DecodeString(req.Signature)
	if err != nil || devicekey.Verify(pub, devicekey.SessionAcceptMessage(id), sig) != nil {
		writeErr(w, http.StatusBadRequest, "invalid_signature", "accept signature invalid")
		return
	}
	tag, err := s.db.Exec(ctx, `UPDATE sessions SET status='active', started_at=now() WHERE id=$1 AND status='requested'`, id)
	if err != nil || tag.RowsAffected() == 0 {
		writeErr(w, http.StatusConflict, "conflict", "session already decided")
		return
	}
	s.hub.Send(x.ControllerID, realtime.Envelope{Type: "session.accepted", SessionID: id})
	s.audit(ctx, &p.UserID, &p.DeviceID, "session.accepted", map[string]any{"session_id": id, "controller_device_id": x.ControllerID}, clientIP(r))
	writeJSON(w, http.StatusOK, map[string]any{"session_id": id, "status": "active"})
}

// POST /v1/sessions/{id}/decline
func (s *Server) handleDeclineSession(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	id := chi.URLParam(r, "id")
	var controller string
	err := s.db.QueryRow(r.Context(), `UPDATE sessions SET status='declined', ended_at=now(), end_reason='declined', ended_by_device_id=$2
		WHERE id=$1 AND remote_device_id=$2 AND status='requested' RETURNING controller_device_id`, id, p.DeviceID).Scan(&controller)
	if err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "no pending session request")
		return
	}
	s.hub.Send(controller, realtime.Envelope{Type: "session.declined", SessionID: id})
	s.audit(r.Context(), &p.UserID, &p.DeviceID, "session.declined", map[string]any{"session_id": id}, clientIP(r))
	writeJSON(w, http.StatusOK, map[string]any{"session_id": id, "status": "declined"})
}

var endReasons = map[string]bool{
	"user_ended": true, "emergency_stop": true, "network_lost": true, "os_capture_stopped": true, "error": true, "cancelled": true,
}

// POST /v1/sessions/{id}/end — either side, any time.
func (s *Server) handleEndSession(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Reason string `json:"reason"`
	}
	if !decode(w, r, &req) {
		return
	}
	if !endReasons[req.Reason] {
		req.Reason = "user_ended"
	}
	p := who(r)
	id := chi.URLParam(r, "id")
	var c, rm string
	err := s.db.QueryRow(r.Context(), `UPDATE sessions SET status='ended', ended_at=now(), end_reason=$3, ended_by_device_id=$2
		WHERE id=$1 AND (controller_device_id=$2 OR remote_device_id=$2) AND status IN ('requested','active')
		RETURNING controller_device_id, remote_device_id`, id, p.DeviceID, req.Reason).Scan(&c, &rm)
	if err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "no open session")
		return
	}
	other := c
	if other == p.DeviceID {
		other = rm
	}
	s.hub.Send(other, realtime.Envelope{Type: "session.ended", SessionID: id, Data: mustJSON(map[string]string{"reason": req.Reason})})
	s.audit(r.Context(), &p.UserID, &p.DeviceID, "session.ended", map[string]any{"session_id": id, "reason": req.Reason}, clientIP(r))
	writeJSON(w, http.StatusOK, map[string]any{"session_id": id, "status": "ended"})
}

func (s *Server) endSessionsForGrant(ctx context.Context, grantID, byDevice, reason string) {
	rows, err := s.db.Query(ctx, `UPDATE sessions SET status='ended', ended_at=now(), end_reason=$3, ended_by_device_id=$2
		WHERE trust_grant_id=$1 AND status IN ('requested','active') RETURNING id, controller_device_id, remote_device_id`, grantID, byDevice, reason)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var id, c, rm string
		if rows.Scan(&id, &c, &rm) == nil {
			ev := realtime.Envelope{Type: "session.ended", SessionID: id, Data: mustJSON(map[string]string{"reason": reason})}
			s.hub.Send(c, ev)
			s.hub.Send(rm, ev)
		}
	}
}

// GET /v1/sessions?status=requested&limit=50 — session history for this device.
func (s *Server) handleListSessions(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	status := r.URL.Query().Get("status")
	rows, err := s.db.Query(r.Context(), `
		SELECT s.id, s.status, s.requested_at, s.started_at, s.ended_at, s.end_reason,
		       s.controller_device_id, c.name, s.remote_device_id, rd.name
		FROM sessions s JOIN devices c ON c.id=s.controller_device_id JOIN devices rd ON rd.id=s.remote_device_id
		WHERE (s.controller_device_id=$1 OR s.remote_device_id=$1) AND ($2='' OR s.status=$2)
		ORDER BY s.requested_at DESC LIMIT $3`, p.DeviceID, status, limit)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer rows.Close()
	type item struct {
		ID                   string     `json:"id"`
		Status               string     `json:"status"`
		Role                 string     `json:"role"` // this device's role
		RequestedAt          time.Time  `json:"requested_at"`
		StartedAt            *time.Time `json:"started_at"`
		EndedAt              *time.Time `json:"ended_at"`
		EndReason            *string    `json:"end_reason"`
		ControllerDeviceID   string     `json:"controller_device_id"`
		ControllerDeviceName string     `json:"controller_device_name"`
		RemoteDeviceID       string     `json:"remote_device_id"`
		RemoteDeviceName     string     `json:"remote_device_name"`
	}
	out := []item{}
	for rows.Next() {
		var it item
		if err := rows.Scan(&it.ID, &it.Status, &it.RequestedAt, &it.StartedAt, &it.EndedAt, &it.EndReason,
			&it.ControllerDeviceID, &it.ControllerDeviceName, &it.RemoteDeviceID, &it.RemoteDeviceName); err != nil {
			s.internal(w, err)
			return
		}
		it.Role = "remote"
		if it.ControllerDeviceID == p.DeviceID {
			it.Role = "controller"
		}
		if it.Status == "requested" && s.now().Sub(it.RequestedAt) > sessionRequestTTL {
			it.Status = "expired"
		}
		out = append(out, it)
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": out})
}

// GET /v1/ice-servers — STUN plus short-lived TURN credentials (coturn REST API scheme).
func (s *Server) handleICEServers(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	servers := []map[string]any{}
	if len(s.cfg.STUNURLs) > 0 {
		servers = append(servers, map[string]any{"urls": s.cfg.STUNURLs})
	}
	ttl := 2 * time.Hour
	if s.cfg.TURNSecret != "" && len(s.cfg.TURNURLs) > 0 {
		user := fmt.Sprintf("%d:%s", s.now().Add(ttl).Unix(), p.DeviceID)
		mac := hmac.New(sha1.New, []byte(s.cfg.TURNSecret))
		mac.Write([]byte(user))
		servers = append(servers, map[string]any{
			"urls": s.cfg.TURNURLs, "username": user,
			"credential": base64.StdEncoding.EncodeToString(mac.Sum(nil)),
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"ice_servers": servers, "ttl": int(ttl.Seconds())})
}

// GET /v1/audit — the account's security/access log (metadata only).
func (s *Server) handleAudit(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	rows, err := s.db.Query(r.Context(), `SELECT a.id, a.type, a.device_id, COALESCE(d.name,''), a.details, a.created_at
		FROM audit_events a LEFT JOIN devices d ON d.id=a.device_id
		WHERE a.user_id=$1 ORDER BY a.id DESC LIMIT 200`, p.UserID)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer rows.Close()
	type ev struct {
		ID         int64           `json:"id"`
		Type       string          `json:"type"`
		DeviceID   *string         `json:"device_id"`
		DeviceName string          `json:"device_name"`
		Details    json.RawMessage `json:"details"`
		CreatedAt  time.Time       `json:"created_at"`
	}
	out := []ev{}
	for rows.Next() {
		var e ev
		if err := rows.Scan(&e.ID, &e.Type, &e.DeviceID, &e.DeviceName, &e.Details, &e.CreatedAt); err != nil {
			s.internal(w, err)
			return
		}
		out = append(out, e)
	}
	writeJSON(w, http.StatusOK, map[string]any{"events": out})
}

// GET /v1/ws — realtime channel. Auth via "Authorization: Bearer" header, or the
// WebSocket subprotocol "bearer.<token>" for clients that cannot set headers.
func (s *Server) handleWS(w http.ResponseWriter, r *http.Request) {
	token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
	var subproto []string
	if token == "" {
		for _, sp := range strings.Split(r.Header.Get("Sec-WebSocket-Protocol"), ",") {
			sp = strings.TrimSpace(sp)
			if strings.HasPrefix(sp, "bearer.") {
				token = strings.TrimPrefix(sp, "bearer.")
				subproto = []string{sp}
			}
		}
	}
	p, err := s.authenticate(r.Context(), token)
	if err != nil {
		writeErr(w, http.StatusUnauthorized, "unauthorized", "invalid or expired token")
		return
	}
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{Subprotocols: subproto, OriginPatterns: s.cfg.WSOrigins})
	if err != nil {
		return
	}
	defer ws.CloseNow()
	s.hub.Send(p.DeviceID, realtime.Envelope{Type: "hello"}) // no-op if not yet registered
	s.hub.Serve(r.Context(), ws, p.DeviceID, s.onRealtimeMessage)
}

// onRealtimeMessage relays WebRTC signaling between the two parties of an active
// (or just-accepted) session. Payloads are opaque to the server and carry
// signatures that the peers verify against keys pinned during pairing.
func (s *Server) onRealtimeMessage(ctx context.Context, deviceID string, msg realtime.Envelope) {
	if msg.Type != "signal" || msg.SessionID == "" || len(msg.Data) == 0 {
		return
	}
	x, err := s.loadSession(ctx, msg.SessionID)
	if err != nil || x.Status != "active" {
		s.hub.Send(deviceID, realtime.Envelope{Type: "error", SessionID: msg.SessionID,
			Data: mustJSON(map[string]string{"code": "session_not_active"})})
		return
	}
	var to string
	switch deviceID {
	case x.ControllerID:
		to = x.RemoteID
	case x.RemoteID:
		to = x.ControllerID
	default:
		return
	}
	s.hub.Send(to, realtime.Envelope{Type: "signal", SessionID: msg.SessionID, From: deviceID, Data: msg.Data})
}
