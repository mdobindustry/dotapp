// Package devicekey handles device identity keys: ECDSA P-256 keys generated in
// hardware on the device (Android Keystore / iOS Secure Enclave). The server only
// ever sees the public key (X.509 SubjectPublicKeyInfo, DER) and verifies
// signatures (ASN.1 DER ECDSA over SHA-256), which is the native output format of
// Android "SHA256withECDSA" and iOS "ecdsaSignatureMessageX962SHA256".
package devicekey

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"fmt"
)

var ErrBadKey = errors.New("device public key must be an ECDSA P-256 SubjectPublicKeyInfo")

// Parse validates and parses a DER-encoded P-256 public key.
func Parse(spki []byte) (*ecdsa.PublicKey, error) {
	pub, err := x509.ParsePKIXPublicKey(spki)
	if err != nil {
		return nil, ErrBadKey
	}
	ec, ok := pub.(*ecdsa.PublicKey)
	if !ok || ec.Curve != elliptic.P256() {
		return nil, ErrBadKey
	}
	return ec, nil
}

// Verify checks a DER ECDSA-SHA256 signature of message by spki.
func Verify(spki, message, sigDER []byte) error {
	pub, err := Parse(spki)
	if err != nil {
		return err
	}
	digest := sha256.Sum256(message)
	if !ecdsa.VerifyASN1(pub, digest[:], sigDER) {
		return errors.New("invalid device signature")
	}
	return nil
}

// Fingerprint is a short, human-comparable identifier of a public key.
func Fingerprint(spki []byte) string {
	sum := sha256.Sum256(spki)
	return fmt.Sprintf("%X", sum[:8])
}

// SAS computes the 6-digit Short Authentication String both devices display during
// pairing. Each device computes it locally from the two public keys; if a server
// substituted a key, the numbers would not match.
func SAS(remoteSPKI, controllerSPKI []byte, pairingID string) string {
	h := sha256.New()
	h.Write([]byte("mdob-sas-v1"))
	h.Write(remoteSPKI)
	h.Write(controllerSPKI)
	h.Write([]byte(pairingID))
	sum := h.Sum(nil)
	return fmt.Sprintf("%06d", binary.BigEndian.Uint32(sum[:4])%1_000_000)
}

// Signed-message builders. Domain-separated so a signature for one purpose can
// never be replayed for another.

func RegisterMessage(challengeID string) []byte {
	return []byte("mdob-register-v1:" + challengeID)
}

func RefreshMessage(refreshToken, timestamp string) []byte {
	return []byte("mdob-refresh-v1:" + refreshToken + ":" + timestamp)
}

func PairApproveMessage(pairingID, controllerDeviceID string) []byte {
	return []byte("mdob-pair-approve-v1:" + pairingID + ":" + controllerDeviceID)
}

func SessionAcceptMessage(sessionID string) []byte {
	return []byte("mdob-session-accept-v1:" + sessionID)
}
