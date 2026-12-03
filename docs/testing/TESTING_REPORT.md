# Testing report

**Date:** 2026-12-03 · **Build:** 0.1.0+1

> Rule 9: a feature is called "working" only after it passes on real devices.
> **No real-device testing has happened yet.** Everything below is automated testing
> in a Linux build environment (no phones, no emulator, no Mac).

## 1. Automated tests

| Suite | Command | Result |
|---|---|---|
| Backend unit + integration (real PostgreSQL 16) | `cd backend && go test ./...` | ✅ all pass |
| Flutter unit + widget | `cd app && flutter test` | ✅ 13 / 13 pass |
| Static analysis | `flutter analyze`, `go vet ./...` | ✅ no issues |

### Backend integration coverage (`internal/api/api_test.go`)
- Email OTP sign-in → device registration with key proof → `/me`
- Refresh rotation; wrong device key rejected; reuse of rotated token revokes all
- Phone OTP: number normalisation, 5 wrong codes lock the challenge
- Bad email/phone, forged key proof rejected
- Full flow over real WebSocket: QR pairing → SAS match → signed approval → realtime
  events → device list (online + grant) → session request → signaling refused before
  accept → forged / wrong-party accept refused → signed accept → signal relayed → ICE
  servers with TURN creds → revoke ends session + notifies → new session refused →
  history + audit log
- PIN pairing: self-pairing blocked, wrong PIN, single use, only remote can approve,
  outsiders cannot read the pairing, reject leaves no grant, wrong QR secret expires it
- Device removal revokes token and grants; cannot remove another account's device

### App tests
- SAS + key fingerprint **identical to the Go implementation** (shared golden vector)
- Signed-message formats match the server
- DTLS fingerprint extraction from SDP
- Touch → remote coordinate mapping with letterboxing
- Remote-side input allow-list (rejects unknown actions, out-of-range coordinates,
  bad package names, oversized text)
- Design system renders in light and dark themes

## 2. Builds
| Artifact | Result |
|---|---|
| Go server binary | ✅ built, smoke-tested (`/healthz`, OTP request in dev mode) |
| Android debug APK | ✅ built (`flutter build apk --debug`), all Kotlin native code compiles |
| Android release APK | ✅ built, 111.8 MB universal, signed with the **debug key** (no release keystore yet); manifest checked: package `com.mdobindustry.remoteaccess`, minSdk 26, target/compile SDK 37, foreground service type `mediaProjection`, Accessibility and Notification-listener services declared, no microphone/location/contacts permissions |
| Docker image / compose | ⬜ not run (no Docker daemon in build environment) |
| iOS | ⬜ requires macOS + Xcode |

## 3. Real-device test plan (to be filled in)

| # | Scenario | Devices | Result |
|---|---|---|---|
| D1 | Sign in by email code, device appears | Android A | ⬜ |
| D2 | QR pairing + SAS match + approve | A ↔ B | ⬜ |
| D3 | PIN pairing | A ↔ B | ⬜ |
| D4 | Session: approve → Android consent → stream visible on controller | A → B | ⬜ |
| D5 | Tap, long-press, swipe/scroll, Back/Home/Recents | A → B | ⬜ |
| D6 | Typing into a text field, Delete, Enter | A → B | ⬜ |
| D7 | Open app from Apps list | A → B | ⬜ |
| D8 | Red border + End session button stops immediately | B | ⬜ |
| D9 | Notification Stop action ends session | B | ⬜ |
| D10 | Revoke trust during session → ends on both | A, B | ⬜ |
| D11 | File A→B and B→A (10 MB, 500 MB), integrity | A ↔ B | ⬜ |
| D12 | Notification sharing on/off | B | ⬜ |
| D13 | Different networks: Wi-Fi ↔ mobile data (TURN) | A, B | ⬜ |
| D14 | Network switch mid-session | A, B | ⬜ |
| D15 | Android 8, 11, 13, 14, 15/16; Samsung, Xiaomi, Pixel | various | ⬜ |
| D16 | Restricted-settings flow on Android 13+ sideload | B | ⬜ |
| D17 | iPhone as controller of Android | iPhone → A | ⬜ |
| D18 | Tablet layouts (Android tablet, iPad) | tablets | ⬜ |
| D19 | 60-minute session: battery, heat, memory | A, B | ⬜ |
