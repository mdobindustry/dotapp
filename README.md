# MDOB Remote Access

**by MDOB INDUSTRY**: securely view and control **your own** devices over the internet.
Full remote control on Android. View & assist on iPhone/iPad, because Apple does not
allow third-party apps to control iOS devices.

| Controller → Remote | Experience |
|---|---|
| Android/iOS → **Android** | Live screen, tap/swipe/long-press, typing, Back/Home/Recents, open apps, lock screen, notifications (opt-in), file transfer |
| Android/iOS → **iPhone/iPad** | View-only screen (broadcast extension, Phase 5), files |

## Status (2026-12-03)

| Phase | State |
|---|---|
| 0 Feasibility | ✅ [docs/phase-0](docs/phase-0) |
| 1 Architecture, DB, security design, structure | ✅ |
| 2 Auth (email/phone OTP), device keys, QR/PIN pairing | ✅ backend tested · app built, **not yet tested on real phones** |
| 3 Android screen sharing | 🟡 implemented, needs real-device testing |
| 4 Android remote touch | 🟡 implemented, needs real-device testing |
| 5 iOS screen sharing | ⬜ extension scaffold only |
| 6 Cross-network (TURN) | 🟡 coturn config + credentials, needs field test |
| 7 Files, notifications, device mgmt | 🟡 implemented, needs real-device testing |
| 8 Security testing & optimisation | ⬜ |
| 9 Store / release builds | 🟡 APK build pipeline ready; iOS needs a Mac |

See the [testing report](docs/testing/TESTING_REPORT.md). Nothing is called "working"
until it passes on real devices.

## Repository layout
```
backend/                  Go API + WebSocket signaling (PostgreSQL)
app/                      Flutter app (Android + iOS UI, WebRTC, pairing, sessions)
native/mdob_remote_native Native modules: android/ (Kotlin) · ios/ (Swift), Pigeon bridge
infra/                    docker-compose (server, Postgres, coturn, Caddy TLS)
docs/                     feasibility, API (OpenAPI), schema, security, deployment, testing
```

## Quick start
- Server: [docs/deployment/DEPLOYMENT.md](docs/deployment/DEPLOYMENT.md)
- Android APK: [docs/android/BUILD_APK.md](docs/android/BUILD_APK.md)
- iOS / TestFlight: [docs/ios/TESTFLIGHT.md](docs/ios/TESTFLIGHT.md)
- API: [docs/api/openapi.yaml](docs/api/openapi.yaml) · DB: [docs/architecture/database-schema.md](docs/architecture/database-schema.md)
- Security: [docs/security/security-checklist.md](docs/security/security-checklist.md)

## Principles
- Every session needs approval on the shared device **and** the OS consent dialog. A red
  border with **End session** is always visible. There is no hidden mode.
- Screen, input, notifications and files are end-to-end encrypted (WebRTC DTLS). Device
  keys are hardware-backed and pinned at pairing, so the server cannot intercept.
- We never bypass operating-system restrictions.
