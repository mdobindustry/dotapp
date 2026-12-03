// Package auth issues and verifies access tokens and handles one-time codes.
package auth

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/pem"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

const issuer = "mdob-remote-access"

// Claims carried by an access token.
type Claims struct {
	UserID   string `json:"sub"`
	DeviceID string `json:"did"`
	jwt.RegisteredClaims
}

// Issuer signs short-lived ES256 access tokens.
type Issuer struct {
	key *ecdsa.PrivateKey
	ttl time.Duration
	now func() time.Time
}

// LoadOrCreateIssuer loads the signing key from dir/jwt-es256.pem, creating it on first start.
func LoadOrCreateIssuer(dir string, ttl time.Duration) (*Issuer, error) {
	path := filepath.Join(dir, "jwt-es256.pem")
	if b, err := os.ReadFile(path); err == nil {
		blk, _ := pem.Decode(b)
		if blk == nil {
			return nil, errors.New("invalid PEM in " + path)
		}
		k, err := x509.ParseECPrivateKey(blk.Bytes)
		if err != nil {
			return nil, fmt.Errorf("parse signing key: %w", err)
		}
		return &Issuer{key: k, ttl: ttl, now: time.Now}, nil
	}
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	der, err := x509.MarshalECPrivateKey(k)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	if err := os.WriteFile(path, pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der}), 0o600); err != nil {
		return nil, err
	}
	return &Issuer{key: k, ttl: ttl, now: time.Now}, nil
}

// NewEphemeralIssuer is used in tests.
func NewEphemeralIssuer(ttl time.Duration) *Issuer {
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	return &Issuer{key: k, ttl: ttl, now: time.Now}
}

// Issue returns a signed access token and its expiry.
func (i *Issuer) Issue(userID, deviceID string) (string, time.Time, error) {
	now := i.now()
	exp := now.Add(i.ttl)
	c := Claims{
		UserID:   userID,
		DeviceID: deviceID,
		RegisteredClaims: jwt.RegisteredClaims{
			Issuer:    issuer,
			Subject:   userID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(exp),
		},
	}
	s, err := jwt.NewWithClaims(jwt.SigningMethodES256, c).SignedString(i.key)
	return s, exp, err
}

// Verify parses and validates an access token.
func (i *Issuer) Verify(token string) (*Claims, error) {
	var c Claims
	_, err := jwt.ParseWithClaims(token, &c, func(t *jwt.Token) (any, error) {
		return &i.key.PublicKey, nil
	}, jwt.WithValidMethods([]string{"ES256"}), jwt.WithIssuer(issuer), jwt.WithTimeFunc(i.now))
	if err != nil {
		return nil, err
	}
	if c.UserID == "" || c.DeviceID == "" {
		return nil, errors.New("token missing subject")
	}
	return &c, nil
}

// RandomToken returns n random bytes, base64url encoded.
func RandomToken(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}

// RandomDigits returns a uniformly random numeric code of the given length.
func RandomDigits(n int) string {
	max := new(big.Int).Exp(big.NewInt(10), big.NewInt(int64(n)), nil)
	v, err := rand.Int(rand.Reader, max)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("%0*d", n, v)
}

// SHA256 hashes high-entropy secrets (refresh tokens, pairing secrets).
func SHA256(s string) []byte {
	h := sha256.Sum256([]byte(s))
	return h[:]
}

// Hasher computes keyed hashes of low-entropy codes (OTP, PIN) so a database
// leak does not allow offline brute force without the server secret.
type Hasher struct{ secret []byte }

func NewHasher(secret string) *Hasher { return &Hasher{secret: []byte(secret)} }

func (h *Hasher) Hash(purpose, value string) []byte {
	m := hmac.New(sha256.New, h.secret)
	m.Write([]byte(purpose))
	m.Write([]byte{0})
	m.Write([]byte(value))
	return m.Sum(nil)
}

func (h *Hasher) Equal(purpose, value string, hash []byte) bool {
	return hmac.Equal(h.Hash(purpose, value), hash)
}
