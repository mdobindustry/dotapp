// Package notify delivers one-time codes by email (SMTP) or SMS (Twilio).
package notify

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"net/smtp"
	"net/url"
	"strings"
	"time"
)

// Sender delivers a one-time sign-in code.
type Sender interface {
	SendCode(ctx context.Context, destination, code string) error
}

// LogSender prints codes to the server log. Development only.
type LogSender struct{ Channel string }

func (l LogSender) SendCode(_ context.Context, dest, code string) error {
	slog.Warn("DEV MODE: one-time code (not delivered)", "channel", l.Channel, "to", dest, "code", code)
	return nil
}

// SMTPSender sends codes by email.
type SMTPSender struct {
	Host, User, Pass, From string
	Port                   int
}

func (s SMTPSender) SendCode(_ context.Context, dest, code string) error {
	if strings.ContainsAny(dest, "\r\n") {
		return fmt.Errorf("invalid email address")
	}
	msg := "From: MDOB Remote Access <" + s.From + ">\r\n" +
		"To: " + dest + "\r\n" +
		"Subject: Your MDOB Remote Access code: " + code + "\r\n" +
		"Content-Type: text/plain; charset=UTF-8\r\n\r\n" +
		"Your sign-in code is " + code + ".\r\n\r\n" +
		"It expires in 10 minutes. If you did not request it, ignore this email.\r\n" +
		"MDOB INDUSTRY will never ask you for this code.\r\n"
	var auth smtp.Auth
	if s.User != "" {
		auth = smtp.PlainAuth("", s.User, s.Pass, s.Host)
	}
	return smtp.SendMail(fmt.Sprintf("%s:%d", s.Host, s.Port), auth, s.From, []string{dest}, []byte(msg))
}

// TwilioSender sends codes by SMS using the Twilio Messages API.
type TwilioSender struct {
	SID, Token, From string
	Client           *http.Client
}

func (t TwilioSender) SendCode(ctx context.Context, dest, code string) error {
	form := url.Values{}
	form.Set("To", dest)
	form.Set("From", t.From)
	form.Set("Body", "MDOB Remote Access code: "+code+". Expires in 10 min. Never share it.")
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		"https://api.twilio.com/2010-04-01/Accounts/"+url.PathEscape(t.SID)+"/Messages.json",
		strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	req.SetBasicAuth(t.SID, t.Token)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	c := t.Client
	if c == nil {
		c = &http.Client{Timeout: 15 * time.Second}
	}
	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 300 {
		return fmt.Errorf("sms provider returned %d", resp.StatusCode)
	}
	return nil
}

// Memory records codes; used by tests.
type Memory struct{ Last map[string]string }

func NewMemory() *Memory { return &Memory{Last: map[string]string{}} }

func (m *Memory) SendCode(_ context.Context, dest, code string) error {
	m.Last[dest] = code
	return nil
}
