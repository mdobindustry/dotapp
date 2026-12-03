package auth

import (
	"testing"
	"time"
)

func TestIssueVerify(t *testing.T) {
	i := NewEphemeralIssuer(time.Minute)
	tok, _, err := i.Issue("u1", "d1")
	if err != nil {
		t.Fatal(err)
	}
	c, err := i.Verify(tok)
	if err != nil || c.UserID != "u1" || c.DeviceID != "d1" {
		t.Fatalf("verify: %v %+v", err, c)
	}
	other := NewEphemeralIssuer(time.Minute)
	if _, err := other.Verify(tok); err == nil {
		t.Fatal("token from another key accepted")
	}
}

func TestExpiredTokenRejected(t *testing.T) {
	i := NewEphemeralIssuer(time.Minute)
	tok, _, _ := i.Issue("u1", "d1")
	i.now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	if _, err := i.Verify(tok); err == nil {
		t.Fatal("expired token accepted")
	}
}

func TestLoadOrCreatePersistsKey(t *testing.T) {
	dir := t.TempDir()
	a, err := LoadOrCreateIssuer(dir, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	tok, _, _ := a.Issue("u", "d")
	b, err := LoadOrCreateIssuer(dir, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := b.Verify(tok); err != nil {
		t.Fatalf("reloaded key cannot verify: %v", err)
	}
}

func TestHasherAndDigits(t *testing.T) {
	h := NewHasher("secret-secret-secret")
	x := h.Hash("otp", "123456")
	if !h.Equal("otp", "123456", x) || h.Equal("otp", "123457", x) || h.Equal("pin", "123456", x) {
		t.Fatal("hasher purpose/value separation broken")
	}
	for i := 0; i < 50; i++ {
		if d := RandomDigits(8); len(d) != 8 {
			t.Fatalf("bad length %q", d)
		}
	}
}
