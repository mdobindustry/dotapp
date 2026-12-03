// Command server runs the MDOB Remote Access API + realtime signaling service.
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/mdobindustry/dotapp/backend/internal/api"
	"github.com/mdobindustry/dotapp/backend/internal/auth"
	"github.com/mdobindustry/dotapp/backend/internal/config"
	"github.com/mdobindustry/dotapp/backend/internal/db"
	"github.com/mdobindustry/dotapp/backend/internal/notify"
	"github.com/mdobindustry/dotapp/backend/internal/realtime"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	if err := run(); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	pool, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()
	if err := db.Migrate(ctx, pool); err != nil {
		return err
	}
	issuer, err := auth.LoadOrCreateIssuer(cfg.KeyDir, cfg.AccessTokenTTL)
	if err != nil {
		return err
	}

	var email, sms notify.Sender
	switch {
	case cfg.SMTPHost != "":
		email = notify.SMTPSender{Host: cfg.SMTPHost, Port: cfg.SMTPPort, User: cfg.SMTPUser, Pass: cfg.SMTPPass, From: cfg.SMTPFrom}
	case cfg.DevMode:
		email = notify.LogSender{Channel: "email"}
	}
	switch {
	case cfg.TwilioSID != "":
		sms = notify.TwilioSender{SID: cfg.TwilioSID, Token: cfg.TwilioToken, From: cfg.TwilioFrom}
	case cfg.DevMode:
		sms = notify.LogSender{Channel: "phone"}
	}
	if email == nil && sms == nil {
		return errors.New("no sign-in channel configured: set MDOB_SMTP_HOST and/or MDOB_TWILIO_SID (or MDOB_DEV_MODE=true)")
	}

	srv := api.New(api.Deps{Config: cfg, DB: pool, Tokens: issuer, Hub: realtime.NewHub(), Email: email, SMS: sms})
	httpSrv := &http.Server{
		Addr:              cfg.ListenAddr,
		Handler:           srv.Router(),
		ReadHeaderTimeout: 10 * time.Second,
	}
	go func() {
		<-ctx.Done()
		sctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = httpSrv.Shutdown(sctx)
	}()
	slog.Info("MDOB Remote Access server listening", "addr", cfg.ListenAddr, "dev_mode", cfg.DevMode)
	if err := httpSrv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}
