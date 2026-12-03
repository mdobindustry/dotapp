package api

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/mdobindustry/dotapp/backend/internal/auth"
	"github.com/mdobindustry/dotapp/backend/internal/devicekey"
)

const (
	otpTTL         = 10 * time.Minute
	otpMaxAttempts = 5
	otpLength      = 6
)

var e164 = regexp.MustCompile(`^\+[1-9][0-9]{7,14}$`)

func normalizeDestination(channel, dest string) (string, bool) {
	dest = strings.TrimSpace(dest)
	switch channel {
	case "email":
		dest = strings.ToLower(dest)
		a, err := mail.ParseAddress(dest)
		if err != nil || a.Address != dest || len(dest) > 254 {
			return "", false
		}
		return dest, true
	case "phone":
		dest = strings.NewReplacer(" ", "", "-", "", "(", "", ")", "").Replace(dest)
		return dest, e164.MatchString(dest)
	}
	return "", false
}

// POST /v1/auth/otp/request
func (s *Server) handleOTPRequest(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Channel     string `json:"channel"`
		Destination string `json:"destination"`
	}
	if !decode(w, r, &req) {
		return
	}
	dest, ok := normalizeDestination(req.Channel, req.Destination)
	if !ok {
		writeErr(w, http.StatusBadRequest, "invalid_destination", "enter a valid email address or phone number in international format (+...)")
		return
	}
	if req.Channel == "phone" && len(s.cfg.SMSAllowedPrefixes) > 0 {
		allowed := false
		for _, p := range s.cfg.SMSAllowedPrefixes {
			if strings.HasPrefix(dest, p) {
				allowed = true
			}
		}
		if !allowed {
			writeErr(w, http.StatusBadRequest, "country_not_supported", "SMS sign-in is not available for this country yet")
			return
		}
	}
	if !s.otpIP.Allow(clientIP(r)) || !s.otpDest.Allow(dest) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many code requests, try again later")
		return
	}
	sender := s.email
	if req.Channel == "phone" {
		sender = s.sms
	}
	if sender == nil {
		writeErr(w, http.StatusServiceUnavailable, "channel_unavailable", req.Channel+" sign-in is not configured on this server")
		return
	}

	code := auth.RandomDigits(otpLength)
	var id string
	err := s.db.QueryRow(r.Context(),
		`INSERT INTO otp_challenges(channel, destination, code_hash, expires_at) VALUES ($1,$2,$3,$4) RETURNING id`,
		req.Channel, dest, s.hasher.Hash("otp", code), s.now().Add(otpTTL)).Scan(&id)
	if err != nil {
		s.internal(w, err)
		return
	}
	if err := sender.SendCode(r.Context(), dest, code); err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"challenge_id": id, "expires_in": int(otpTTL.Seconds())})
}

type deviceInfo struct {
	Name       string `json:"name"`
	Platform   string `json:"platform"`
	Model      string `json:"model"`
	OSVersion  string `json:"os_version"`
	AppVersion string `json:"app_version"`
	PublicKey  string `json:"public_key"` // base64 SPKI DER, P-256
}

type tokenResponse struct {
	AccessToken      string    `json:"access_token"`
	AccessExpiresAt  time.Time `json:"access_expires_at"`
	RefreshToken     string    `json:"refresh_token"`
	RefreshExpiresAt time.Time `json:"refresh_expires_at"`
	UserID           string    `json:"user_id"`
	DeviceID         string    `json:"device_id"`
}

// POST /v1/auth/otp/verify — verifies the code, creates the user on first sign-in
// and registers this device with its hardware public key.
func (s *Server) handleOTPVerify(w http.ResponseWriter, r *http.Request) {
	var req struct {
		ChallengeID string     `json:"challenge_id"`
		Code        string     `json:"code"`
		Device      deviceInfo `json:"device"`
		KeyProof    string     `json:"key_proof"` // base64 DER signature of RegisterMessage(challenge_id)
	}
	if !decode(w, r, &req) {
		return
	}
	if !s.verifyIP.Allow(clientIP(r)) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many attempts, try again later")
		return
	}
	d := req.Device
	d.Name = strings.TrimSpace(d.Name)
	if d.Name == "" || len(d.Name) > 64 || (d.Platform != "android" && d.Platform != "ios") {
		writeErr(w, http.StatusBadRequest, "invalid_device", "device name (1-64 chars) and platform android|ios are required")
		return
	}
	pub, err1 := base64.StdEncoding.DecodeString(d.PublicKey)
	proof, err2 := base64.StdEncoding.DecodeString(req.KeyProof)
	if err1 != nil || err2 != nil {
		writeErr(w, http.StatusBadRequest, "invalid_key", "public_key and key_proof must be base64")
		return
	}
	if err := devicekey.Verify(pub, devicekey.RegisterMessage(req.ChallengeID), proof); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_key", "device key proof failed")
		return
	}

	ctx := r.Context()
	tx, err := s.db.Begin(ctx)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer tx.Rollback(ctx) //nolint:errcheck

	var channel, dest string
	var hash []byte
	var attempts int
	var expires time.Time
	var consumed *time.Time
	err = tx.QueryRow(ctx, `SELECT channel, destination, code_hash, attempts, expires_at, consumed_at
		FROM otp_challenges WHERE id=$1 FOR UPDATE`, req.ChallengeID).Scan(&channel, &dest, &hash, &attempts, &expires, &consumed)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_code", "code is invalid or expired")
		return
	}
	if consumed != nil || s.now().After(expires) || attempts >= otpMaxAttempts {
		writeErr(w, http.StatusBadRequest, "invalid_code", "code is invalid or expired")
		return
	}
	if !s.hasher.Equal("otp", strings.TrimSpace(req.Code), hash) {
		// Count the failed attempt outside the transaction (release its row lock first).
		_ = tx.Rollback(ctx)
		_, _ = s.db.Exec(context.WithoutCancel(ctx), `UPDATE otp_challenges SET attempts=attempts+1 WHERE id=$1`, req.ChallengeID)
		writeErr(w, http.StatusBadRequest, "invalid_code", "code is invalid or expired")
		return
	}
	if _, err := tx.Exec(ctx, `UPDATE otp_challenges SET consumed_at=now() WHERE id=$1`, req.ChallengeID); err != nil {
		s.internal(w, err)
		return
	}

	col := "email"
	if channel == "phone" {
		col = "phone"
	}
	var userID string
	err = tx.QueryRow(ctx, `SELECT id FROM users WHERE `+col+`=$1`, dest).Scan(&userID)
	newUser := false
	if isNoRows(err) {
		newUser = true
		err = tx.QueryRow(ctx, `INSERT INTO users(`+col+`) VALUES ($1) RETURNING id`, dest).Scan(&userID)
	}
	if err != nil {
		s.internal(w, err)
		return
	}

	var deviceID, owner string
	err = tx.QueryRow(ctx, `SELECT id, user_id FROM devices WHERE public_key=$1`, pub).Scan(&deviceID, &owner)
	switch {
	case isNoRows(err):
		err = tx.QueryRow(ctx, `INSERT INTO devices(user_id, name, platform, model, os_version, app_version, public_key)
			VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING id`,
			userID, d.Name, d.Platform, d.Model, d.OSVersion, d.AppVersion, pub).Scan(&deviceID)
		if err != nil {
			s.internal(w, err)
			return
		}
	case err != nil:
		s.internal(w, err)
		return
	case owner != userID:
		writeErr(w, http.StatusConflict, "key_in_use", "this device key belongs to another account")
		return
	default:
		_, err = tx.Exec(ctx, `UPDATE devices SET name=$2, model=$3, os_version=$4, app_version=$5, revoked_at=NULL WHERE id=$1`,
			deviceID, d.Name, d.Model, d.OSVersion, d.AppVersion)
		if err != nil {
			s.internal(w, err)
			return
		}
	}

	resp, err := s.issueTokens(ctx, tx, userID, deviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	if err := tx.Commit(ctx); err != nil {
		s.internal(w, err)
		return
	}
	s.audit(ctx, &userID, &deviceID, "auth.sign_in", map[string]any{"channel": channel, "new_user": newUser}, clientIP(r))
	writeJSON(w, http.StatusOK, resp)
}

func (s *Server) issueTokens(ctx context.Context, tx pgx.Tx, userID, deviceID string) (*tokenResponse, error) {
	access, accessExp, err := s.tokens.Issue(userID, deviceID)
	if err != nil {
		return nil, err
	}
	refresh := auth.RandomToken(32)
	refreshExp := s.now().Add(s.cfg.RefreshTokenTTL)
	if _, err := tx.Exec(ctx, `INSERT INTO refresh_tokens(device_id, token_hash, expires_at) VALUES ($1,$2,$3)`,
		deviceID, auth.SHA256(refresh), refreshExp); err != nil {
		return nil, err
	}
	return &tokenResponse{
		AccessToken: access, AccessExpiresAt: accessExp,
		RefreshToken: refresh, RefreshExpiresAt: refreshExp,
		UserID: userID, DeviceID: deviceID,
	}, nil
}

// POST /v1/auth/refresh — rotates the refresh token. Requires a fresh signature from
// the device key, so a stolen refresh token is useless on another device.
func (s *Server) handleRefresh(w http.ResponseWriter, r *http.Request) {
	var req struct {
		DeviceID     string `json:"device_id"`
		RefreshToken string `json:"refresh_token"`
		Timestamp    string `json:"timestamp"` // unix seconds
		Signature    string `json:"signature"` // base64 DER of RefreshMessage(refresh_token, timestamp)
	}
	if !decode(w, r, &req) {
		return
	}
	ts, err := strconv.ParseInt(req.Timestamp, 10, 64)
	if err != nil || s.now().Sub(time.Unix(ts, 0)).Abs() > 5*time.Minute {
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "stale or invalid timestamp")
		return
	}
	sig, err := base64.StdEncoding.DecodeString(req.Signature)
	if err != nil {
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "invalid signature encoding")
		return
	}
	ctx := r.Context()
	tx, err := s.db.Begin(ctx)
	if err != nil {
		s.internal(w, err)
		return
	}
	defer tx.Rollback(ctx) //nolint:errcheck

	var userID string
	var pub []byte
	var devRevoked *time.Time
	err = tx.QueryRow(ctx, `SELECT user_id, public_key, revoked_at FROM devices WHERE id=$1`, req.DeviceID).Scan(&userID, &pub, &devRevoked)
	if err != nil || devRevoked != nil {
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "unknown or revoked device")
		return
	}
	if err := devicekey.Verify(pub, devicekey.RefreshMessage(req.RefreshToken, req.Timestamp), sig); err != nil {
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "device signature invalid")
		return
	}
	var tokID string
	var expires time.Time
	var rotated, revoked *time.Time
	err = tx.QueryRow(ctx, `SELECT id, expires_at, rotated_at, revoked_at FROM refresh_tokens
		WHERE token_hash=$1 AND device_id=$2 FOR UPDATE`, auth.SHA256(req.RefreshToken), req.DeviceID).Scan(&tokID, &expires, &rotated, &revoked)
	if err != nil {
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "unknown refresh token")
		return
	}
	if rotated != nil {
		// Reuse of an already-rotated token: possible theft. Revoke the whole family.
		_ = tx.Rollback(ctx)
		_, _ = s.db.Exec(context.WithoutCancel(ctx), `UPDATE refresh_tokens SET revoked_at=now() WHERE device_id=$1 AND revoked_at IS NULL`, req.DeviceID)
		s.audit(ctx, &userID, &req.DeviceID, "auth.refresh_reuse_detected", nil, clientIP(r))
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "refresh token reuse detected; sign in again")
		return
	}
	if revoked != nil || s.now().After(expires) {
		writeErr(w, http.StatusUnauthorized, "invalid_refresh", "refresh token expired")
		return
	}
	if _, err := tx.Exec(ctx, `UPDATE refresh_tokens SET rotated_at=now() WHERE id=$1`, tokID); err != nil {
		s.internal(w, err)
		return
	}
	resp, err := s.issueTokens(ctx, tx, userID, req.DeviceID)
	if err != nil {
		s.internal(w, err)
		return
	}
	if err := tx.Commit(ctx); err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// POST /v1/auth/logout — revokes this device's refresh tokens.
func (s *Server) handleLogout(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	if _, err := s.db.Exec(r.Context(), `UPDATE refresh_tokens SET revoked_at=now() WHERE device_id=$1 AND revoked_at IS NULL`, p.DeviceID); err != nil {
		s.internal(w, err)
		return
	}
	s.audit(r.Context(), &p.UserID, &p.DeviceID, "auth.sign_out", nil, clientIP(r))
	w.WriteHeader(http.StatusNoContent)
}

// GET /v1/me
func (s *Server) handleMe(w http.ResponseWriter, r *http.Request) {
	p := who(r)
	var email, phone *string
	var name, plan string
	var created time.Time
	err := s.db.QueryRow(r.Context(), `SELECT email, phone, display_name, plan, created_at FROM users WHERE id=$1`, p.UserID).
		Scan(&email, &phone, &name, &plan, &created)
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"user_id": p.UserID, "device_id": p.DeviceID, "email": email, "phone": phone,
		"display_name": name, "plan": plan, "created_at": created,
	})
}

// PATCH /v1/me
func (s *Server) handleUpdateMe(w http.ResponseWriter, r *http.Request) {
	var req struct {
		DisplayName string `json:"display_name"`
	}
	if !decode(w, r, &req) {
		return
	}
	name := strings.TrimSpace(req.DisplayName)
	if len(name) > 64 {
		writeErr(w, http.StatusBadRequest, "invalid_name", "display name too long")
		return
	}
	if _, err := s.db.Exec(r.Context(), `UPDATE users SET display_name=$2 WHERE id=$1`, who(r).UserID, name); err != nil {
		s.internal(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
