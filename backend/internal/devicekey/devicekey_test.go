package devicekey

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"testing"
)

func newKey(t *testing.T, curve elliptic.Curve) (*ecdsa.PrivateKey, []byte) {
	t.Helper()
	k, err := ecdsa.GenerateKey(curve, rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	spki, err := x509.MarshalPKIXPublicKey(&k.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	return k, spki
}

func sign(t *testing.T, k *ecdsa.PrivateKey, msg []byte) []byte {
	d := sha256.Sum256(msg)
	s, err := ecdsa.SignASN1(rand.Reader, k, d[:])
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestVerify(t *testing.T) {
	k, spki := newKey(t, elliptic.P256())
	msg := RegisterMessage("abc")
	if err := Verify(spki, msg, sign(t, k, msg)); err != nil {
		t.Fatalf("valid signature rejected: %v", err)
	}
	if err := Verify(spki, RegisterMessage("other"), sign(t, k, msg)); err == nil {
		t.Fatal("signature over different message accepted")
	}
	other, _ := newKey(t, elliptic.P256())
	if err := Verify(spki, msg, sign(t, other, msg)); err == nil {
		t.Fatal("signature from another key accepted")
	}
}

func TestParseRejectsOtherCurves(t *testing.T) {
	_, spki := newKey(t, elliptic.P384())
	if _, err := Parse(spki); err == nil {
		t.Fatal("P-384 key accepted")
	}
	if _, err := Parse([]byte("garbage")); err == nil {
		t.Fatal("garbage accepted")
	}
}

func TestSASDeterministicAndKeyDependent(t *testing.T) {
	_, a := newKey(t, elliptic.P256())
	_, b := newKey(t, elliptic.P256())
	_, c := newKey(t, elliptic.P256())
	s1 := SAS(a, b, "p1")
	if len(s1) != 6 || s1 != SAS(a, b, "p1") {
		t.Fatalf("SAS not deterministic 6 digits: %q", s1)
	}
	if SAS(a, c, "p1") == s1 && SAS(a, b, "p2") == s1 {
		t.Fatal("SAS does not depend on inputs")
	}
}

// Golden vector shared with app/test/crypto_test.dart: both implementations
// must produce the same SAS and fingerprint.
func TestSASGoldenVector(t *testing.T) {
	a := make([]byte, 91)
	b := make([]byte, 91)
	for i := range a {
		a[i], b[i] = 1, 2
	}
	if got := SAS(a, b, "pairing-123"); got != "274904" {
		t.Fatalf("SAS golden vector changed: %s", got)
	}
	if got := Fingerprint(a); got != "614E82506390A420" {
		t.Fatalf("fingerprint golden vector changed: %s", got)
	}
}
