package api

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/mdobindustry/dotapp/backend/internal/realtime"
)

type deviceView struct {
	ID           string     `json:"id"`
	Name         string     `json:"name"`
	Platform     string     `json:"platform"`
	Model        string     `json:"model"`
	OSVersion    string     `json:"os_version"`
	AppVersion   string     `json:"app_version"`
	PublicKey    string     `json:"public_key"`
	Capabilities []string   `json:"capabilities"`
	Online       bool       `json:"online"`
	LastSeenAt   *time.Time `json:"last_seen_at"`
	IsCurrent    bool       `json:"is_current"`
	OwnedByMe    bool       `json:"owned_by_me"`
	// Trust grant letting the current device control this device, if any.
	ControlGrantID *string `json:"control_grant_id"`
	// Trust grant letting this device control the current device, if any.
	ControlledByGrantID *string `json:"controlled_by_grant_id"`
}

// GET /v1/devices — the caller's own devices plus every device linked by an active trust grant.
func (s *Server) handleListDevices(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	rows, err := s.db.Query(r.Context(), `
		SELECT d.id, d.name, d.platform, d.model, d.os_version, d.app_version, d.public_key,
		       d.capabilities, d.last_seen_at, d.user_id = $1,
		       (SELECT id FROM trust_grants t WHERE t.controller_device_id=$2 AND t.remote_device_id=d.id AND t.revoked_at IS NULL),
		       (SELECT id FROM trust_grants t WHERE t.controller_device_id=d.id AND t.remote_device_id=$2 AND t.revoked_at IS NULL)
		FROM devices d
		WHERE d.revoked_at IS NULL AND (
		      d.user_id = $1
		   OR d.id IN (SELECT remote_device_id FROM trust_grants WHERE controller_device_id=$2 AND revoked_at IS NULL)
		   OR d.id IN (SELECT controller_device_id FROM trust_grants WHERE remote_device_id=$2 AND revoked_at IS NULL))
		ORDER BY d.id = $2 DESC, d.name`, p.UserID, p.DeviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer rows.Close()
	out := []deviceView{}
	for rows.Next() {
		var d deviceView
		var pub, caps []byte
		if err := rows.Scan(&d.ID, &d.Name, &d.Platform, &d.Model, &d.OSVersion, &d.AppVersion, &pub, &caps,
			&d.LastSeenAt, &d.OwnedByMe, &d.ControlGrantID, &d.ControlledByGrantID); err != nil {
			s.internal(w, err)
			return
		}
		d.PublicKey = base64.StdEncoding.EncodeToString(pub)
		_ = json.Unmarshal(caps, &d.Capabilities)
		if d.Capabilities == nil {
			d.Capabilities = []string{}
		}
		d.IsCurrent = d.ID == p.DeviceID
		d.Online = s.hub.Online(d.ID)
		out = append(out, d)
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": out})
}

var knownCapabilities = map[string]bool{
	"screen": true, "input": true, "files": true, "notifications": true, "annotations": true,
}

// PATCH /v1/devices/current — rename, set push token, report capabilities.
func (s *Server) handleUpdateCurrentDevice(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name         *string   `json:"name"`
		PushProvider *string   `json:"push_provider"`
		PushToken    *string   `json:"push_token"`
		Capabilities *[]string `json:"capabilities"`
		AppVersion   *string   `json:"app_version"`
		OSVersion    *string   `json:"os_version"`
	}
	if !decode(w, r, &req) {
		return
	}
	p := who(r)
	ctx := r.Context()
	if req.Name != nil {
		n := strings.TrimSpace(*req.Name)
		if n == "" || len(n) > 64 {
			writeErr(w, http.StatusBadRequest, "invalid_name", "name must be 1-64 characters")
			return
		}
		if _, err := s.db.Exec(ctx, `UPDATE devices SET name=$2 WHERE id=$1`, p.DeviceID, n); err != nil {
			s.internal(w, err)
			return
		}
	}
	if req.PushToken != nil {
		if req.PushProvider == nil || (*req.PushProvider != "fcm" && *req.PushProvider != "apns") {
			writeErr(w, http.StatusBadRequest, "invalid_push", "push_provider must be fcm or apns")
			return
		}
		if _, err := s.db.Exec(ctx, `UPDATE devices SET push_provider=$2, push_token=$3 WHERE id=$1`, p.DeviceID, *req.PushProvider, *req.PushToken); err != nil {
			s.internal(w, err)
			return
		}
	}
	if req.Capabilities != nil {
		for _, c := range *req.Capabilities {
			if !knownCapabilities[c] {
				writeErr(w, http.StatusBadRequest, "invalid_capability", "unknown capability "+c)
				return
			}
		}
		b, _ := json.Marshal(*req.Capabilities)
		if _, err := s.db.Exec(ctx, `UPDATE devices SET capabilities=$2 WHERE id=$1`, p.DeviceID, b); err != nil {
			s.internal(w, err)
			return
		}
	}
	if req.AppVersion != nil || req.OSVersion != nil {
		if _, err := s.db.Exec(ctx, `UPDATE devices SET app_version=COALESCE($2, app_version), os_version=COALESCE($3, os_version) WHERE id=$1`,
			p.DeviceID, req.AppVersion, req.OSVersion); err != nil {
			s.internal(w, err)
			return
		}
	}
	w.WriteHeader(http.StatusNoContent)
}

// DELETE /v1/devices/{id} — remove one of the caller's own devices (e.g. lost phone).
// Revokes its tokens and every trust grant, and ends its sessions immediately.
func (s *Server) handleRemoveDevice(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	id := chi.URLParam(r, "id")
	ctx := r.Context()
	tag, err := s.db.Exec(ctx, `UPDATE devices SET revoked_at=now(), push_token=NULL WHERE id=$1 AND user_id=$2 AND revoked_at IS NULL`, id, p.UserID)
	if err != nil {
		s.internal(w, err)
		return
	}
	if tag.RowsAffected() == 0 {
		writeErr(w, http.StatusNotFound, "not_found", "device not found")
		return
	}
	_, _ = s.db.Exec(ctx, `UPDATE refresh_tokens SET revoked_at=now() WHERE device_id=$1 AND revoked_at IS NULL`, id)
	s.revokeGrantsWhere(ctx, `controller_device_id=$1 OR remote_device_id=$1`, id, p.DeviceID)
	s.hub.Disconnect(id)
	s.audit(ctx, &p.UserID, &p.DeviceID, "device.removed", map[string]any{"device_id": id}, clientIP(r))
	w.WriteHeader(http.StatusNoContent)
}

// revokeGrantsWhere revokes matching active grants, ends their sessions and notifies both sides.
func (s *Server) revokeGrantsWhere(ctx context.Context, where string, arg any, byDevice string) {
	rows, err := s.db.Query(ctx, `UPDATE trust_grants SET revoked_at=now(), revoked_by_device_id=$2
		WHERE revoked_at IS NULL AND (`+where+`) RETURNING id, controller_device_id, remote_device_id`, arg, byDevice)
	if err != nil {
		return
	}
	type g struct{ id, c, r string }
	var gs []g
	for rows.Next() {
		var x g
		if rows.Scan(&x.id, &x.c, &x.r) == nil {
			gs = append(gs, x)
		}
	}
	rows.Close()
	for _, x := range gs {
		s.endSessionsForGrant(ctx, x.id, byDevice, "access_revoked")
		ev := realtime.Envelope{Type: "trust.revoked", Data: mustJSON(map[string]string{"grant_id": x.id})}
		s.hub.Send(x.c, ev)
		s.hub.Send(x.r, ev)
	}
}

func mustJSON(v any) json.RawMessage {
	b, _ := json.Marshal(v)
	return b
}
