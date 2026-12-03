// Package api implements the MDOB Remote Access REST API and the realtime
// WebSocket endpoint. See docs/api/openapi.yaml for the contract.
package api

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/mdobindustry/dotapp/backend/internal/auth"
	"github.com/mdobindustry/dotapp/backend/internal/config"
	"github.com/mdobindustry/dotapp/backend/internal/notify"
	"github.com/mdobindustry/dotapp/backend/internal/ratelimit"
	"github.com/mdobindustry/dotapp/backend/internal/realtime"
)

// Server holds dependencies shared by handlers.
type Server struct {
	cfg       config.Config
	db        *pgxpool.Pool
	tokens    *auth.Issuer
	hasher    *auth.Hasher
	hub       *realtime.Hub
	email     notify.Sender
	sms       notify.Sender
	now       func() time.Time
	otpIP     *ratelimit.Limiter
	otpDest   *ratelimit.Limiter
	pinIP     *ratelimit.Limiter
	verifyIP  *ratelimit.Limiter
	sessionRq *ratelimit.Limiter
}

type Deps struct {
	Config config.Config
	DB     *pgxpool.Pool
	Tokens *auth.Issuer
	Hub    *realtime.Hub
	Email  notify.Sender
	SMS    notify.Sender
}

func New(d Deps) *Server {
	return &Server{
		cfg:       d.Config,
		db:        d.DB,
		tokens:    d.Tokens,
		hasher:    auth.NewHasher(d.Config.OTPSecret),
		hub:       d.Hub,
		email:     d.Email,
		sms:       d.SMS,
		now:       time.Now,
		otpIP:     ratelimit.New(10, 15*time.Minute),
		otpDest:   ratelimit.New(5, 15*time.Minute),
		pinIP:     ratelimit.New(10, 15*time.Minute),
		verifyIP:  ratelimit.New(30, 15*time.Minute),
		sessionRq: ratelimit.New(30, time.Minute),
	}
}

// Router builds the HTTP handler.
func (s *Server) Router() http.Handler {
	r := chi.NewRouter()
	r.Use(middleware.RequestID)
	r.Use(middleware.RealIP)
	r.Use(middleware.Recoverer)
	r.Use(securityHeaders)
	r.Use(middleware.RequestSize(256 * 1024))

	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		if err := s.db.Ping(ctx); err != nil {
			writeErr(w, http.StatusServiceUnavailable, "db_unavailable", "database unavailable")
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	r.Route("/v1", func(r chi.Router) {
		r.Post("/auth/otp/request", s.handleOTPRequest)
		r.Post("/auth/otp/verify", s.handleOTPVerify)
		r.Post("/auth/refresh", s.handleRefresh)

		r.Group(func(r chi.Router) {
			r.Use(s.requireAuth)
			r.Post("/auth/logout", s.handleLogout)

			r.Get("/me", s.handleMe)
			r.Patch("/me", s.handleUpdateMe)
			r.Get("/devices", s.handleListDevices)
			r.Patch("/devices/current", s.handleUpdateCurrentDevice)
			r.Delete("/devices/{id}", s.handleRemoveDevice)

			r.Post("/pairings", s.handleCreatePairing)
			r.Post("/pairings/claim", s.handleClaimPairing)
			r.Get("/pairings/{id}", s.handleGetPairing)
			r.Post("/pairings/{id}/approve", s.handleApprovePairing)
			r.Post("/pairings/{id}/reject", s.handleRejectPairing)

			r.Get("/trust", s.handleListTrust)
			r.Delete("/trust/{id}", s.handleRevokeTrust)

			r.Post("/sessions", s.handleRequestSession)
			r.Get("/sessions", s.handleListSessions)
			r.Post("/sessions/{id}/accept", s.handleAcceptSession)
			r.Post("/sessions/{id}/decline", s.handleDeclineSession)
			r.Post("/sessions/{id}/end", s.handleEndSession)

			r.Get("/ice-servers", s.handleICEServers)
			r.Get("/audit", s.handleAudit)
		})

		// WebSocket authenticates itself (token in Sec-WebSocket-Protocol or query).
		r.Get("/ws", s.handleWS)
	})
	return r
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Cache-Control", "no-store")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Strict-Transport-Security", "max-age=63072000")
		next.ServeHTTP(w, r)
	})
}

// ----- auth middleware -----

type ctxKey int

const principalKey ctxKey = 1

type principal struct {
	UserID   string
	DeviceID string
}

func (s *Server) authenticate(ctx context.Context, token string) (*principal, error) {
	c, err := s.tokens.Verify(token)
	if err != nil {
		return nil, err
	}
	// Device must still exist and not be revoked — revocation takes effect immediately.
	var revoked *time.Time
	err = s.db.QueryRow(ctx, `SELECT revoked_at FROM devices WHERE id=$1 AND user_id=$2`, c.DeviceID, c.UserID).Scan(&revoked)
	if err != nil || revoked != nil {
		return nil, errors.New("device revoked")
	}
	return &principal{UserID: c.UserID, DeviceID: c.DeviceID}, nil
}

func (s *Server) requireAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := r.Header.Get("Authorization")
		if !strings.HasPrefix(h, "Bearer ") {
			writeErr(w, http.StatusUnauthorized, "unauthorized", "missing bearer token")
			return
		}
		p, err := s.authenticate(r.Context(), strings.TrimPrefix(h, "Bearer "))
		if err != nil {
			writeErr(w, http.StatusUnauthorized, "unauthorized", "invalid or expired token")
			return
		}
		_, _ = s.db.Exec(r.Context(), `UPDATE devices SET last_seen_at=now() WHERE id=$1`, p.DeviceID)
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), principalKey, p)))
	})
}

func who(r *http.Request) *principal { return r.Context().Value(principalKey).(*principal) }

// ----- helpers -----

type apiError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, status int, code, msg string) {
	writeJSON(w, status, map[string]apiError{"error": {Code: code, Message: msg}})
}

func decode(w http.ResponseWriter, r *http.Request, v any) bool {
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_request", "invalid JSON body")
		return false
	}
	return true
}

func (s *Server) internal(w http.ResponseWriter, err error) {
	slog.Error("internal error", "err", err)
	writeErr(w, http.StatusInternalServerError, "internal", "internal server error")
}

func clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func isNoRows(err error) bool { return errors.Is(err, pgx.ErrNoRows) }

// audit appends a security event. Never include user content in details.
func (s *Server) audit(ctx context.Context, userID, deviceID *string, typ string, details map[string]any, ip string) {
	if details == nil {
		details = map[string]any{}
	}
	b, _ := json.Marshal(details)
	if _, err := s.db.Exec(ctx, `INSERT INTO audit_events(user_id, device_id, type, details, ip) VALUES ($1,$2,$3,$4,$5)`,
		userID, deviceID, typ, b, ip); err != nil {
		slog.Error("audit write failed", "type", typ, "err", err)
	}
}

func ptr(s string) *string { return &s }
