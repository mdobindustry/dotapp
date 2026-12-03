# 03 — Recommended Technology Stack

Each choice includes the reason it was picked and the alternatives considered.

## 1. Mobile application

| Layer | Choice | Why | Alternatives considered |
|---|---|---|---|
| Shared UI and app logic | **Flutter (Dart, stable channel)** | One codebase for phone and tablet UI on both platforms, strong theming (dark/light), mature WebRTC plugin, good performance for video rendering. | React Native (weaker WebRTC/native-module ergonomics for this case), fully native ×2 (double UI cost). |
| State management | **Riverpod** | Testable, compile-safe, no `BuildContext` coupling. | Bloc (more boilerplate), Provider. |
| Navigation | **go_router** | Declarative, deep links (pairing links), adaptive layouts. | auto_route. |
| Flutter ↔ native bridge | **Pigeon** (type-safe platform channels) | Generated, typed Kotlin/Swift/Dart APIs with no string-typed method channels. | Raw MethodChannel. |
| WebRTC (Controller rendering, data channels) | **flutter_webrtc** | Widely used, works on Android and iOS, supports data channels and renderers. | LiveKit SDK (SFU-centric, see §3). |
| Android native module | **Kotlin**, module `mdob_remote_android` | MediaProjection capture, foreground services, AccessibilityService (input + overlay), NotificationListenerService, FCM. Uses the native WebRTC SDK (`io.github.webrtc-sdk:android`, the same build flutter_webrtc uses) for capture tracks. | — |
| iOS native module | **Swift**, module `mdob_remote_ios` + target **`MDOBBroadcastExtension`** | ReplayKit Broadcast Upload Extension with its own lightweight WebRTC peer, VideoToolbox H.264, App Group, Keychain sharing, APNs. | — |
| Secure storage | **flutter_secure_storage** (Keystore / Keychain) + native key management for device identity keys | Hardware-backed keys: Android Keystore/StrongBox, iOS Secure Enclave (P-256). | — |
| QR | **mobile_scanner** (scan), **qr_flutter** (display) | Maintained, camera is used only on the scan screen. | — |
| Local DB | **drift (SQLite)** | Offline cache of devices, session history, transfer checkpoints. | Isar, Hive. |
| Push | **firebase_messaging** (FCM, Android) + **native APNs** on iOS | Standard. We avoid using FCM on iOS so that a single provider does not see all traffic. Optional. | — |
| Crash reporting | **Sentry** (PII scrubbing enabled) | Self-hostable, Flutter + native symbols. | Firebase Crashlytics. |
| Testing | `flutter_test`, `integration_test`, **Patrol** (native dialogs), JUnit + Robolectric (Kotlin), XCTest (Swift) | Covers unit, widget, integration and native layers. | — |

## 2. Backend

| Component | Choice | Why |
|---|---|---|
| Language | **Go** | High-concurrency WebSockets with a small memory footprint, a single static binary, strong standard library crypto, simple deployment. (TypeScript/NestJS is an acceptable alternative if the team prefers JS.) |
| REST API | Go + **chi** router, **OpenAPI 3.1** spec first (`oapi-codegen`) | Contract-first. The Dart client is generated from the same spec. |
| Signaling | Go WebSocket service (`nhooyr/websocket` / `coder/websocket`) | Session negotiation: SDP/ICE relay, presence, approval flow. Stateless nodes plus Redis pub/sub. |
| Database | **PostgreSQL 16+** | Relational integrity for users, devices, trust and audit logs. Row-level security option. |
| Cache / presence / pub-sub | **Redis 7** (or Valkey) | Online presence, session routing across signaling nodes, rate limiting. |
| Migrations | **goose** or **atlas** | Versioned SQL migrations. |
| Auth | Own OIDC-compatible token service: **Sign in with Apple**, **Google**, **email OTP**. Access JWT (ES256, 10–15 min) + rotating opaque refresh tokens bound to the device key (proof-of-possession signature). | Apple 4.8 compliance. No passwords to leak. |
| Push | APNs (token-based .p8) + FCM HTTP v1 | Direct providers. |
| STUN/TURN | **coturn** (self-hosted, TURN REST API shared-secret, time-limited credentials), *or* a managed TURN service at launch | Self-hosted costs less at scale. Managed is faster to start. Decided per region. |
| Media server | **None in v1 (pure P2P)** | 1:1 sessions don't need an SFU. P2P keeps media end-to-end encrypted and cheaper. An SFU (LiveKit/mediasoup) is only reconsidered for multi-viewer sessions. |
| Object storage | Not needed in v1 | Files go peer-to-peer. The server never stores user files. |
| Observability | OpenTelemetry → Prometheus + Grafana + Loki; Sentry for errors | Metrics: connect time, relay ratio, session success rate. |
| Infra as code | **Terraform** + Docker images; **Kubernetes** (managed) *or* plain VMs with Docker Compose for MVP | Start simple, scale when needed. |
| CI/CD | **GitHub Actions** + **Fastlane** (store uploads) + Codemagic as an optional macOS fallback | Automated tests, Android AAB/APK builds, iOS TestFlight uploads. |

## 3. Why P2P WebRTC (and not an SFU or a custom protocol)

- **End-to-end encryption by default:** DTLS-SRTP keys are negotiated between the two
  devices. A TURN relay forwards ciphertext. With fingerprint signing (see
  architecture §5), even our own servers cannot read or alter a session.
- **Lowest latency:** a direct path where possible, which matters for touch control.
- **Built-in NAT traversal, congestion control, hardware codecs** on both platforms.
- **A custom protocol** (raw sockets + custom codec) would re-implement all of the above
  with a worse security record.

## 4. Repository layout (proposed for Phase 1)

```
dotapp/
├── app/                         # Flutter application (MDOB Remote Access)
│   ├── lib/
│   │   ├── core/                # theme, routing, DI, errors, logging
│   │   ├── design_system/       # MDOB INDUSTRY reusable widgets & tokens
│   │   ├── features/
│   │   │   ├── auth/
│   │   │   ├── devices/         # device list, cards, status
│   │   │   ├── pairing/         # QR / PIN pairing, approvals
│   │   │   ├── session/         # controller viewer, remote host flow
│   │   │   ├── files/
│   │   │   ├── notifications/
│   │   │   └── settings/        # security, audit log, trusted devices
│   │   └── platform/            # Pigeon-generated bridges
│   ├── android/                 # Flutter Android host app
│   ├── ios/                     # Flutter iOS host app + MDOBBroadcastExtension target
│   └── test/ integration_test/
├── native/
│   ├── android/mdob_remote_android/   # Kotlin module (capture, input, notifications)
│   └── ios/mdob_remote_ios/           # Swift package (broadcast, keys, push)
├── backend/
│   ├── cmd/api/  cmd/signaling/
│   ├── internal/ (auth, devices, pairing, sessions, audit, push, turn)
│   ├── migrations/
│   └── api/openapi.yaml
├── infra/                       # Terraform, coturn config, docker-compose
├── docs/                        # all documentation (this folder)
└── .github/workflows/           # CI
```
