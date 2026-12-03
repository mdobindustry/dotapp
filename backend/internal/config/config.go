// Package config loads server configuration from environment variables.
package config

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	ListenAddr  string // e.g. ":8080"
	DatabaseURL string
	// Directory where the server's JWT signing key is kept (generated on first start).
	KeyDir string
	// Secret used to HMAC one-time codes and PINs. Must be long and random in production.
	OTPSecret string
	// Development mode: OTP codes are printed to the log instead of being sent.
	DevMode bool

	AccessTokenTTL  time.Duration
	RefreshTokenTTL time.Duration

	// TURN (coturn "use-auth-secret" REST API mode).
	TURNSecret string
	TURNURLs   []string
	STUNURLs   []string

	// Email delivery (SMTP). Empty host => log-only in dev mode.
	SMTPHost string
	SMTPPort int
	SMTPUser string
	SMTPPass string
	SMTPFrom string

	// SMS delivery (Twilio Messages API). Empty SID => log-only in dev mode.
	TwilioSID   string
	TwilioToken string
	TwilioFrom  string

	// Comma-separated E.164 country prefixes allowed for SMS (anti SMS-pumping), e.g. "+92,+971".
	SMSAllowedPrefixes []string
	// WSOrigins lists extra browser origins (host patterns) allowed to open the
	// WebSocket, e.g. a local browser preview. Mobile apps send no Origin header.
	WSOrigins []string
}

func env(key, def string) string {
	if v, ok := os.LookupEnv(key); ok && v != "" {
		return v
	}
	return def
}

func list(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

// Load reads configuration and validates required values.
func Load() (Config, error) {
	port, _ := strconv.Atoi(env("MDOB_SMTP_PORT", "587"))
	c := Config{
		ListenAddr:         env("MDOB_LISTEN_ADDR", ":8080"),
		DatabaseURL:        env("MDOB_DATABASE_URL", "postgres://mdob:mdob@localhost:5432/mdob?sslmode=disable"),
		KeyDir:             env("MDOB_KEY_DIR", "./data/keys"),
		OTPSecret:          env("MDOB_OTP_SECRET", ""),
		DevMode:            env("MDOB_DEV_MODE", "false") == "true",
		AccessTokenTTL:     15 * time.Minute,
		RefreshTokenTTL:    60 * 24 * time.Hour,
		TURNSecret:         env("MDOB_TURN_SECRET", ""),
		TURNURLs:           list(env("MDOB_TURN_URLS", "")),
		STUNURLs:           list(env("MDOB_STUN_URLS", "stun:stun.l.google.com:19302")),
		SMTPHost:           env("MDOB_SMTP_HOST", ""),
		SMTPPort:           port,
		SMTPUser:           env("MDOB_SMTP_USER", ""),
		SMTPPass:           env("MDOB_SMTP_PASS", ""),
		SMTPFrom:           env("MDOB_SMTP_FROM", ""),
		TwilioSID:          env("MDOB_TWILIO_SID", ""),
		TwilioToken:        env("MDOB_TWILIO_TOKEN", ""),
		TwilioFrom:         env("MDOB_TWILIO_FROM", ""),
		SMSAllowedPrefixes: list(env("MDOB_SMS_ALLOWED_PREFIXES", "")),
		WSOrigins:          list(env("MDOB_WS_ORIGINS", "")),
	}
	if c.OTPSecret == "" {
		if !c.DevMode {
			return c, fmt.Errorf("MDOB_OTP_SECRET is required outside dev mode")
		}
		c.OTPSecret = "dev-only-insecure-otp-secret"
	}
	if len(c.OTPSecret) < 16 && !c.DevMode {
		return c, fmt.Errorf("MDOB_OTP_SECRET must be at least 16 characters")
	}
	return c, nil
}
