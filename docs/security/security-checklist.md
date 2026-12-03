# Security checklist

Status key: ✅ implemented + automated test · 🟡 implemented, needs real-device verification · ⬜ planned

## Identity & authentication
| # | Control | Status | Where |
|---|---|---|---|
| A1 | Password-less sign-in (email / SMS one-time code) | ✅ | `backend/internal/api/auth_handlers.go` |
| A2 | OTP stored as HMAC (server secret), 10 min expiry, 5 attempts, single use | ✅ | `TestOTPWrongCodeLocksAfterAttempts` |
| A3 | Rate limits: OTP per IP + per destination, verify per IP | ✅ | `ratelimit` |
| A4 | SMS country allow-list against SMS pumping | ✅ | `MDOB_SMS_ALLOWED_PREFIXES` |
| A5 | No user enumeration on code request | ✅ | same response for new/existing users |
| A6 | Hardware device key (Keystore/StrongBox, Secure Enclave), non-exportable | 🟡 | `DeviceKeyStore.kt`, `DeviceKeyStore.swift` |
| A7 | Device registration requires proof of key possession | ✅ | `TestOTPRejectsBadInputAndKeyProof` |
| A8 | Access token ES256, 15 min | ✅ | `auth/tokens.go` |
| A9 | Refresh token rotation + reuse detection + device-key signature | ✅ | `TestOTPSignInAndRefreshRotation` |
| A10 | Device removal revokes tokens, grants and sessions immediately | ✅ | `TestRemovedDeviceLosesAccess` |
| A11 | Tokens stored in Keystore/Keychain-backed secure storage | 🟡 | `core/token_store.dart` |

## Pairing & authorization
| # | Control | Status |
|---|---|---|
| P1 | One-time QR secret (192-bit) / 8-digit PIN, 5 min, single use | ✅ |
| P2 | PIN/secret brute force: attempt counter + per-IP/per-device limits | ✅ |
| P3 | Short Authentication String compared by the human on both screens | ✅ (Go/Dart golden vector) |
| P4 | Approval signed by the remote device key | ✅ |
| P5 | Peer public keys pinned locally at pairing | 🟡 |
| P6 | Sessions only between devices with an active grant | ✅ |
| P7 | Either side can revoke at any time; active sessions end | ✅ |
| P8 | Each session needs explicit owner approval, signed, valid 2 min | ✅ |

## Session (end-to-end)
| # | Control | Status |
|---|---|---|
| S1 | Media + data over WebRTC DTLS-SRTP / DTLS-SCTP (peer-to-peer; TURN relays ciphertext) | 🟡 |
| S2 | DTLS fingerprint signed by device key and verified against pinned key (anti-MITM by server) | 🟡 |
| S3 | Server relays signaling only for active sessions and only between its two parties | ✅ |
| S4 | Remote validates every input command against an allow-list | ✅ (`protocol_test.dart`) |
| S5 | Input ignored unless session active + overlay visible (native check) | 🟡 |
| S6 | Always-visible red border + "End session" button (Android) | 🟡 |
| S7 | Foreground-service notification with Stop action | 🟡 |
| S8 | OS consent each session (MediaProjection / ReplayKit) — never bypassed | 🟡 |
| S9 | File transfer integrity: SHA-256 verified, failed files deleted | 🟡 |
| S10 | Notifications forwarded only when owner toggles it in that session; never stored | 🟡 |
| S11 | No microphone or camera capture (camera only for QR scan screen) | ✅ (manifest review) |
| S12 | TURN credentials short-lived (HMAC, 2 h), private-IP peers denied in coturn | ✅ config |

## Transport & server
| # | Control | Status |
|---|---|---|
| T1 | TLS (Caddy automatic certificates); app refuses plain http except LAN dev | ✅ |
| T2 | Android `usesCleartextTraffic=false`, `allowBackup=false` | ✅ |
| T3 | Security headers, request size limit, JSON unknown-field rejection | ✅ |
| T4 | Append-only audit log visible to owner | ✅ |
| T5 | Secrets via env file (never in git); `.gitignore` covers keystores / `.env` | ✅ |
| T6 | Certificate pinning in the app | ⬜ (planned, needs the final domain) |
| T7 | External penetration test before public release | ⬜ |
| T8 | OWASP MASVS L2 review | ⬜ Phase 8 |

## Abuse prevention ("no hidden surveillance")
- No hidden mode exists in the code: capture is impossible without the OS dialog, and
  input is impossible without the visible overlay.
- Pairing needs physical access to the remote device (code shown on its screen) **and**
  approval on it.
- "Trusted devices" screen shows everyone who can access the device; revoke is one tap.
- Every pairing and session appears in the security log and session history.
