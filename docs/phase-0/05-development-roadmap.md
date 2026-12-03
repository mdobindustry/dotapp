# 05 — Development Roadmap

**Assumed team:** 1 Flutter engineer, 1 Android (Kotlin) engineer, 1 iOS (Swift)
engineer, 1 backend engineer, plus part-time QA/security and part-time UI/UX designer.
Durations scale with team size. With a smaller team, expect about 1.5–2× longer.

| Phase | Scope | Duration (est.) | Exit criteria (all need tests) |
|---|---|---|---|
| **0** Feasibility *(this document)* | Platform analysis, matrix, stack, architecture, roadmap, infra | done → **your approval** | Decisions in report §10 answered |
| **0b** Spikes *(recommended)* | Android capture→WebRTC→touch; iOS broadcast extension memory test; carrier NAT/relay test | 2 weeks | Spike report with measured latency, memory, relay ratio |
| **1** Architecture & foundations | Monorepo, CI, design system (MDOB INDUSTRY brand, dark/light), full DB schema, OpenAPI spec, threat model, signaling protocol spec, coding standards | 3 weeks | CI green, documents approved, app shell runs on both platforms |
| **2** Auth, registration, pairing | Apple/Google/email-OTP sign-in, device keys, device registration, QR + PIN pairing, SAS approval, trusted-device list, revoke | 4 weeks | Unit + API + integration tests; pairing works between 2 real devices |
| **3** Android screen sharing | Foreground service, MediaProjection → WebRTC, viewer on Android and iOS, quality indicator, reconnect | 4 weeks | Stream across 2 networks incl. TURN; real-device matrix pass |
| **4** Android remote touch control | Accessibility service, prominent disclosure, gesture/text/nav/app launch, overlay indicator + emergency stop, policy enforcement | 4 weeks | Input latency measured; Play-policy checklist complete |
| **5** iOS screen sharing & assistance | Broadcast extension + WebRTC, App Group handoff, annotations, remote stop, (optional PiP evaluation) | 5 weeks | 30-min stable broadcast on oldest supported device within memory limit |
| **6** Cross-platform connectivity | All 4 platform pairs, network handover, ICE restart, regional TURN, background request flows (FCM/APNs), OEM battery guides | 3 weeks | Pair-matrix tests pass on real devices across carriers |
| **7** Files, notifications, device mgmt | P2P resumable file transfer, notification relay (Android), device status, session history & audit UI | 4 weeks | Integrity (SHA-256) tests, large-file + interruption tests |
| **8** Security, performance, bugs | Pen test (internal + external recommended), OWASP MASVS L2 checklist, load test signaling, battery/thermal profiling, accessibility audit, bug bash | 4 weeks | Security checklist signed off, Testing Report published |
| **9** Release builds | Signed AAB (Play) + APK, iOS archive → TestFlight → App Store, store listings, privacy labels, Play declarations, deployment docs | 2–3 weeks + store review time | Internal/closed test tracks and TestFlight live |

**Total: roughly 9–10 months** from approval to public store release, including spikes
and review buffers. A first internal Android ↔ Android demo is possible around the end of
Phase 4 (about 4.5 months).

## Testing strategy (applies to every phase)

- **Unit tests:** Dart domain/application layers, Go services, Kotlin/Swift modules.
- **Widget/golden tests:** design-system components, dark/light themes, phone/tablet layouts.
- **API contract tests:** against the OpenAPI spec.
- **Integration/E2E:** Patrol/integration_test on real devices (handles OS dialogs).
- **Real-device matrix (minimum):** Android 8, 11, 13, 14, 15 and latest; Samsung, Pixel,
  Xiaomi, Oppo/Vivo; one Android tablet. iPhone SE (2nd gen)/XR-class, a recent iPhone,
  one iPad. Wi-Fi ↔ mobile data from two carriers, and a restrictive network (TURN over TLS).
- **Rule:** a feature is marked "Working" only after it passes on real devices. Results go
  in the Testing Report.

## Deliverables mapping

| Deliverable | Produced in |
|---|---|
| Technical feasibility report | Phase 0 ✅ (draft) |
| Software architecture document | Phase 0 (high level) → Phase 1 (detailed) |
| Database schema | Phase 1 |
| API documentation (OpenAPI) | Phase 1, updated each phase |
| Complete source code | Phases 1–8 |
| Android APK/AAB | Phase 9 (internal test builds from Phase 3) |
| iOS build + TestFlight instructions | Phase 9 (internal TestFlight from Phase 5) |
| Testing report | Phase 8 |
| Security checklist | Phase 1 (draft) → Phase 8 (signed off) |
| Deployment documentation | Phase 1 (dev) → Phase 9 (production) |

## Accounts and prerequisites you will need

- **Apple Developer Program** membership (paid yearly) and a Mac with Xcode, or cloud
  macOS CI, for iOS builds.
- **Google Play Console** developer account (one-time fee).
- Firebase project (FCM) and an APNs auth key (.p8).
- A domain for the API/signaling/TURN (for example `api.<your-domain>`) with TLS.
- A cloud provider account (see `06-infrastructure-requirements.md`).
- Privacy policy and terms of service URLs (required by both stores).
