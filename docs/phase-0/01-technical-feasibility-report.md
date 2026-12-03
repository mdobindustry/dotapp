# 01 — Technical Feasibility Report (Android & iOS/iPadOS)

**Product:** MDOB Remote Access (by MDOB INDUSTRY)
**Repository:** `dotapp`
**Phase:** 0 — Technical feasibility and platform capability analysis
**Status:** Draft for approval
**Date:** 2026-12-03

> **Verification note.** Everything here comes from official platform documentation,
> published store policies and known platform behaviour. **None of it has been tested
> on real devices yet.** Each capability gets a status, and becomes "Verified" only
> after it passes on the real-device test matrix (see `05-development-roadmap.md`,
> Phase 8). API behaviour changes between OS releases. Every item marked
> *"re-check at implementation"* must be confirmed against the SDK we target at that time.

---

## 1. Executive summary

| Question | Answer |
|---|---|
| Can an **Android** device be viewed remotely over the internet? | **Yes.** Uses `MediaProjection` plus WebRTC. A person on the device must give consent **each session** (Android 14+). |
| Can an **Android** device be **controlled** remotely (touch, swipe, type, Back/Home)? | **Yes.** Uses an `AccessibilityService` that the user enables in Settings. Google Play requires a declaration and a prominent disclosure. |
| Can an **iPhone/iPad** screen be viewed remotely? | **Yes, view-only.** Uses a ReplayKit Broadcast Upload Extension. The user must start the broadcast **by hand, every session**. |
| Can an **iPhone/iPad** be **controlled** remotely (touch, type, open apps)? | **No.** iOS has no public API that lets a third-party app inject input into other apps or the system. **We will not offer this, and we will not attempt workarounds.** |
| Can **any device act as the Controller**? | **Yes.** Android, iPhone and iPad can all view a remote stream and send input. Input is only *applied* when the remote device is Android. |
| Can devices in different cities or countries connect? | **Yes.** WebRTC with STUN for NAT traversal, and TURN relays as a fallback for restrictive networks (carrier CGNAT, corporate firewalls). |
| Can we offer true end-to-end encryption? | **Yes, for media, control and files.** WebRTC DTLS-SRTP runs peer-to-peer, and TURN relays only encrypted packets. We add **identity-key signing of the DTLS fingerprints** so the signaling server cannot carry out a man-in-the-middle attack. |
| Fully **unattended** access (no one at the remote device)? | **Not possible on stock Android 14+ or on iOS** without OEM/enterprise-privileged APIs. v1 supports *attended* sessions plus an "owner pre-approval" flow (§4.3). |

**Overall verdict: FEASIBLE**, provided the product scope accepts the iOS limitations and
the Android consent model. The biggest product risk is not technical. It is **user
expectation**: users must understand that an iPhone can be *viewed and assisted*, but
not *controlled*.

---

## 2. Roles and terminology

| Term | Meaning |
|---|---|
| **Controller** | The device the user operates. It views the remote screen and sends input. |
| **Remote Device (Host)** | The device that shares its screen and, on Android only, accepts input. |
| **Session** | One approved, time-bounded connection between a Controller and a Remote Device. |
| **Trusted device** | A device the owner has paired and approved earlier. Trust can be revoked at any time. |
| **Attended session** | A person is physically at the Remote Device and accepts the OS consent prompt. |

Any installation can switch between the two roles. A device can be a Controller in
one session and a Remote Device in another, but never both at the same time (v1).

---

## 3. Android capability analysis

### 3.1 Screen capture — `MediaProjection`

| Item | Detail |
|---|---|
| API | `MediaProjectionManager.createScreenCaptureIntent()` → `MediaProjection` → `VirtualDisplay` → `Surface` → WebRTC video track. |
| Min SDK | Works from API 21. We target **minSdk 26 (Android 8.0)** and **targetSdk = latest stable** (re-check at implementation). |
| Consent | A system dialog ("Start now") appears. **The app cannot suppress or auto-accept it.** |
| Android 10+ | Capture must run inside a foreground service declared with `foregroundServiceType="mediaProjection"`. |
| Android 14+ | **Consent is required for every capture session.** The consent result can be used only once, and `createVirtualDisplay` can be called only once per `MediaProjection`. The foreground service must start *after* consent is given. |
| Android 14 QPR2+ / 15 | The user may choose to share **a single app** instead of the entire screen. The Controller UI must handle "partial" sharing: if the user switches away from the shared app, the stream is blank. |
| Android 15+ | The system hides notification content and one-time passwords from the shared screen while a projection is active. This is a platform privacy feature and we will not work around it. |
| Secure content | Windows that use `FLAG_SECURE` (banking apps, DRM video, some password fields) appear **black** in the stream. This cannot be bypassed and we will not try to. |
| Lock screen | When the device locks, capture may show the lock screen or stop, depending on OEM and version. **Remote unlock will not be implemented** (a security decision). |
| Audio | System audio capture (`AudioPlaybackCapture`, API 29+) is possible but **out of scope for v1**. The microphone is never captured. |
| Play policy | Since Android 14 targeting, Play Console requires a **foreground service type declaration** (with a demo video) for `mediaProjection`. |

**Feasibility: ✅ Feasible (attended).**

### 3.2 Remote input — `AccessibilityService`

| Item | Detail |
|---|---|
| Tap / swipe / long-press / pinch | `AccessibilityService.dispatchGesture()` with `GestureDescription` (API 24+). Multi-stroke gestures are supported, which covers pinch. |
| Scroll | A swipe gesture, or `ACTION_SCROLL_FORWARD/BACKWARD` on the scrollable node. |
| Back / Home / Recents / Notifications / Quick Settings | `performGlobalAction(GLOBAL_ACTION_*)`. |
| Lock screen (remote "lock now") | `GLOBAL_ACTION_LOCK_SCREEN` (API 28+). Useful as a security feature. |
| Typing | `ACTION_SET_TEXT` on the focused editable node. It replaces the whole field, so we send the full field value. Per-key typing is not available to accessibility services. Some custom views (games, some WebViews) may not accept text. |
| User enablement | The user must enable the service in **Settings → Accessibility**. The app can only deep-link there. |
| Android 13+ "Restricted settings" | For apps **sideloaded** (APK installed outside an app store), Android blocks enabling the Accessibility service until the user allows it in *App info → ⋮ → Allow restricted settings*. **Play Store installs are not affected.** This strongly favours distributing through Google Play. |
| Play policy | Remote-control use of the Accessibility API is a permitted use, **but it requires the Accessibility declaration form, an in-app prominent disclosure and consent screen, and the store listing must describe it.** `isAccessibilityTool` must be `false`, because we are not a disability-assistance tool. |
| Visible indicator | While a session is active, the service draws a `TYPE_ACCESSIBILITY_OVERLAY` border and banner ("MDOB session active — tap to end"). This does **not** need `SYSTEM_ALERT_WINDOW`, and it doubles as the **emergency disconnect** button. |
| Will **not** be done | Using accessibility to auto-tap OS consent dialogs, read passwords, or act when no session is active. These actions break both our security rules and Play policy. |

**Feasibility: ✅ Feasible.**

### 3.3 Opening and using installed apps

- List launchable apps with a `<queries>` entry for `ACTION_MAIN` + `CATEGORY_LAUNCHER`.
  This avoids the restricted `QUERY_ALL_PACKAGES` permission.
- Launch apps with `getLaunchIntentForPackage()`. Android 10+ restricts starting
  activities from the background, but an app whose Accessibility service is bound by
  the system is exempt (re-check at implementation). Fallback: perform a remote tap on
  the launcher icon.
- **Feasibility: ✅ Feasible**, except for content protected by `FLAG_SECURE` (see 3.1).

### 3.4 Notifications

- `NotificationListenerService`. The user grants *Notification access* in Settings.
- Notifications are forwarded **only during an active session, and only if the owner
  enabled the feature**. They are sent over the end-to-end-encrypted data channel and
  never stored on our servers.
- Android 15+ redacts sensitive notification content (for example OTPs) for listeners
  that are not trusted system apps. We accept this.
- Play policy: this is a sensitive permission. It needs a disclosure and a matching
  store-listing description.
- **Feasibility: ✅ Feasible.**

### 3.5 File transfer

- **Sending:** the user picks files through the Storage Access Framework
  (`ACTION_OPEN_DOCUMENT`) or the Android 13+ Photo Picker. No broad storage
  permission is needed.
- **Receiving:** files are saved to `Downloads/MDOB Remote Access/` through `MediaStore`
  (scoped storage). No `MANAGE_EXTERNAL_STORAGE` permission, which Play rejects for
  this kind of app.
- **Remote browsing of the whole file system:** not offered. It would need
  `MANAGE_EXTERNAL_STORAGE` and would conflict with the "no hidden surveillance" rule.
  The user on each side picks what to send.
- Long transfers run in a foreground service. The `dataSync` type has a daily time limit
  on Android 15+; we will choose the correct foreground-service type at implementation.
- **Feasibility: ✅ Feasible.**

### 3.6 Incoming sessions while the app is in the background

- Android Doze and app-standby kill long-lived sockets. Incoming session requests
  therefore arrive through **FCM high-priority data messages**. The app then shows a
  notification ("*Ali's Pixel wants to connect — Approve / Decline*").
- Android 14+ restricts full-screen intents to calling and alarm apps, so we use a
  heads-up notification instead.
- **OEM battery killers** (Xiaomi/HyperOS, Oppo/ColorOS, Vivo, Huawei, some Samsung
  modes) can delay or block FCM for apps the user has not whitelisted. The app shows a
  guided "Allow background activity" setup for each OEM.
- **Devices without Google Play Services** (Huawei after 2019, some Chinese-market
  devices) cannot receive FCM. Options: HMS Push Kit, or a user-enabled persistent
  foreground service. **Proposed: out of scope for v1** (decision needed, see §7).

### 3.7 Unattended access (no person at the Remote Device)

- On stock Android 14+, **every screen-capture session needs a human tap** on the
  system consent dialog. There is **no legitimate way** for a normal app to skip it.
- Routes that do exist: OEM partner SDKs (for example Samsung Knox remote-support
  APIs), system-signed or pre-installed builds, or enterprise device-owner deployments.
  All of them need commercial agreements or managed devices.
- **v1 decision (proposed):** attended sessions only. "Trusted device + owner
  pre-approval" removes *our* approval step, but the OS consent tap still remains.
  Unattended access through OEM SDKs becomes a later, separate track.

### 3.8 Android tablets

Same APIs as phones. Only layout changes (responsive UI, landscape, larger touch
targets). Samsung DeX and other desktop modes are to be tested, not promised.

---

## 4. iOS / iPadOS capability analysis

### 4.1 Screen capture — ReplayKit Broadcast Upload Extension

| Item | Detail |
|---|---|
| API | `RPBroadcastSampleHandler` in a **Broadcast Upload Extension** target. The host app offers `RPSystemBroadcastPickerView` so the user can start the broadcast. |
| Start | **The user must tap the picker (or Control Center → Screen Recording → MDOB) every session.** The app cannot start a whole-device broadcast programmatically. |
| Indicator | iOS shows the red recording indicator in the status bar or Dynamic Island. We cannot and will not hide it. |
| Memory limit | Broadcast extensions have a **tight memory limit (around 50 MB, not officially documented; re-check).** The extension must use hardware H.264 (VideoToolbox), downscale frames, and keep the WebRTC footprint small. **This is the highest engineering risk on iOS.** |
| Architecture choice | The extension runs its own WebRTC peer connection and sends video directly. The main app handles signaling and approval, and hands session credentials to the extension through an **App Group** with a shared Keychain access group. |
| Protected content | DRM video and secure text fields appear blank. |
| Lock / interruptions | The broadcast may pause or end when the device locks or receives a call. Behaviour must be verified on a device. |
| Remote stop | The extension can end itself with `finishBroadcastWithError`, so a **remote disconnect works**. |
| In-app only option | `RPScreenRecorder.startCapture` captures **only our own app**. It is not useful for device assistance. |

**Feasibility: ✅ Feasible (view-only, user-initiated each session).**

### 4.2 Remote control of an iPhone/iPad — NOT POSSIBLE

| Wanted capability | iOS reality |
|---|---|
| Inject touch, swipe or scroll into other apps / the system | **No public API.** Sandboxing forbids it. |
| Type into other apps | **No.** |
| Press Home / Back / open Control Center | **No.** |
| Open arbitrary installed apps | **No.** An app cannot list installed apps, and URL schemes only work for declared schemes, in the foreground, with user context. |
| Read other apps' notifications | **No API.** |
| Drive Switch Control / AssistiveTouch / Voice Control remotely | **No.** These are user-operated accessibility features with no third-party control API. |
| MDM | MDM can configure and lock devices, but **cannot inject input or stream the screen**. |

Apple's own FaceTime/SharePlay screen sharing supports remote control between Apple
devices on recent iOS versions. That is an Apple-only feature with no API for us. We can
mention it in our Help screen as a user alternative.

**What we offer instead ("Permitted Remote Assistance" on iOS):**
1. A live view-only screen stream (4.1).
2. A **pointer and annotation layer**: the Controller draws arrows and circles, which
   appear **inside the MDOB app** on the iPhone as a guidance overlay. Option to
   evaluate: show the annotation feed in **Picture-in-Picture** (`AVPictureInPictureController`
   with video-call content, iOS 15+), so it floats above other apps. PiP for this use
   carries **App Review risk**, so it is optional and needs a review.
3. An optional voice channel, only with explicit microphone permission and a visible
   indicator. **Proposed for after v1.**
4. Step-by-step text instructions, chat, and file sending.

**Feasibility of iOS remote control: ❌ Not feasible. This is stated plainly in the app,
the store listing and onboarding.**

### 4.3 iOS / iPadOS as Controller

Fully feasible. It views the stream (WebRTC), sends touch, gesture and keyboard events
to **Android** Remote Devices, transfers files, and manages devices.
App Store Guideline 4.2.7 (remote desktop clients) allows controlling *user-owned* hosts.
That matches our model, where users connect their *own* paired devices.

### 4.4 Background behaviour and incoming requests

- iOS suspends apps in the background. Sockets and WebRTC die about 30 seconds after
  backgrounding unless a broadcast extension is actively running.
- Incoming session requests arrive as **APNs alert notifications** (time-sensitive
  interruption level). The user taps, the app opens, the user approves, then starts the
  broadcast.
- **PushKit/VoIP pushes will not be used** unless we later add a real CallKit voice
  call. Misusing VoIP pushes leads to App Store rejection, and iOS terminates apps that
  receive a VoIP push without reporting a call.

### 4.5 File transfer on iOS

- **Sending:** `UIDocumentPickerViewController` (Files) and `PHPickerViewController`
  (Photos). No full photo-library permission is needed.
- **Receiving:** files go into the app's Documents folder, exposed in the Files app
  (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`), with a Share sheet.
- Transfers need the app in the foreground. If backgrounded, they pause and resume
  using chunk checkpoints.
- **Feasibility: ✅ Feasible (foreground).**

### 4.6 iPad

The same APIs apply. Requirements: responsive layouts, Split View, Slide Over and
Stage Manager support, landscape, and a keyboard/trackpad on the Controller side
(hardware keyboard → remote typing on Android).

### 4.7 App Store review considerations

- **5.1.1 / 2.5.14:** explicit consent and a clear indicator when recording or sharing
  user activity. ✅ Built into the design.
- **4.2.7:** remote desktop clients only for user-owned hosts. ✅
- **4.8:** if we offer Google sign-in, we must also offer Sign in with Apple (or an
  equivalent privacy-focused login). ✅ Planned.
- Store screenshots and copy must not imply iPhone remote control. ✅

---

## 5. Cross-platform connection matrix

| Controller → Remote | View screen | Touch / type / gestures | Open apps | Notifications | Files | Remote disconnect |
|---|---|---|---|---|---|---|
| Android → Android | ✅ | ✅ | ✅ | ✅ (opt-in) | ✅ | ✅ |
| iOS/iPadOS → Android | ✅ | ✅ | ✅ | ✅ (opt-in) | ✅ | ✅ |
| Android → iOS/iPadOS | ✅ view-only | ❌ (annotations only) | ❌ | ❌ | ✅ | ✅ |
| iOS/iPadOS → iOS/iPadOS | ✅ view-only | ❌ (annotations only) | ❌ | ❌ | ✅ | ✅ |

The full matrix is in `02-feature-comparison-matrix.md`.

---

## 6. Networking feasibility (different cities and countries)

- **WebRTC ICE** tries direct host and server-reflexive (STUN) candidates first, then
  falls back to **TURN** (UDP, then TCP, then TLS on port 443 for strict firewalls).
- Mobile carriers often use **CGNAT or symmetric NAT**, so a meaningful share of
  mobile-to-mobile sessions will need TURN. **Planning assumption: 20–35% of sessions
  relayed.** This is not a measurement; we will measure it in beta.
- TURN servers must be **geographically close to users** (latency). The deployment
  regions depend on the target markets (decision needed).
- Bandwidth per session: about 0.5–2.5 Mbps for 720p H.264/VP8 at 15–30 fps, adapted
  to the network with WebRTC congestion control. Details in `06-infrastructure-requirements.md`.
- Network handover (Wi-Fi ↔ mobile data): ICE restart plus automatic reconnect inside a
  grace window.

**Feasibility: ✅ Feasible.**

---

## 7. Security feasibility

| Requirement | Approach | Feasible? |
|---|---|---|
| End-to-end encryption | WebRTC DTLS-SRTP (media) and DTLS-SCTP (data channels) between peers. TURN cannot decrypt. **The DTLS fingerprints in the SDP are signed with each device's identity key (P-256), which the peer pinned at pairing.** This blocks a malicious or compromised signaling server from a man-in-the-middle attack. | ✅ |
| Hardware-backed device keys | Android Keystore (StrongBox where available) and iOS Secure Enclave. **We use ECDSA P-256**, because the Secure Enclave only supports P-256 and Ed25519 in Android Keystore needs API 33+. | ✅ |
| Secure authentication | OIDC (Sign in with Apple, Google) plus email one-time code. Short-lived access tokens, rotating refresh tokens bound to the device key. | ✅ |
| Explicit consent | Our approval prompt **plus** the OS consent (MediaProjection / ReplayKit). Two independent layers. | ✅ |
| No hidden surveillance | Persistent notification, accessibility overlay border, iOS red indicator. Sessions can never start silently. | ✅ |
| No unauthorized microphone or camera access | The app **does not request** camera permission except for scanning QR codes (only on the pairing screen), and does not request the microphone in v1. | ✅ |
| Session history and access logs | Server-side audit log (metadata only: who, when, duration, features used), visible to the owner. **No screen content is ever stored.** | ✅ |
| Emergency disconnect | Overlay button / notification action / in-app button / ReplayKit stop. Each one immediately tears down the peer connection, then informs the server. | ✅ |
| Revoke access any time | The owner revokes trust; the server invalidates it; the device deletes the pinned key; any active session ends. | ✅ |
| Secure token storage | Android Keystore-wrapped storage / iOS Keychain (`AfterFirstUnlockThisDeviceOnly`), through `flutter_secure_storage` or a native wrapper. | ✅ |

---

## 8. Risk register

| # | Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|---|
| R1 | iOS broadcast extension exceeds its memory limit and iOS kills it | High | High | Spike in Phase 0b. Hardware encoder, 720p cap, frame-rate cap, memory profiling in Instruments. |
| R2 | Users expect iPhone remote control | High | High | Clear onboarding, capability badges on each device card, honest store copy. |
| R3 | Google Play rejects the Accessibility / FGS declarations | Medium | High | Follow the policy exactly. Prominent disclosure, demo video, early internal-track submission. |
| R4 | App Store rejection (consent, PiP use, login rules) | Medium | High | Early TestFlight external review. PiP behind a feature flag. |
| R5 | OEM battery optimizations block incoming requests | High | Medium | OEM-specific guidance screens, FCM high priority, "keep ready" toggle using a foreground service. |
| R6 | High TURN relay ratio raises costs | Medium | Medium | Measure in beta, adaptive bitrate, regional TURN, usage limits per plan. |
| R7 | Android OS updates change MediaProjection or Accessibility rules | Medium | Medium | Track Android betas. Abstract capture behind an interface. |
| R8 | Abuse of the app as stalkerware | Medium | Very high | Mandatory visible indicators, pairing needs physical access plus on-device approval, no hidden mode, a "Who can see this device" screen, audit logs, abuse-report flow. |
| R9 | Unattended access is expected for the user's own devices | High | Medium | Explain clearly. Offer OEM SDK track later. |
| R10 | Devices without Google services (Huawei) | Medium | Low/Med | Out of v1, or HMS Push (decision). |

---

## 9. Spikes to run before full Phase 1 commitment (recommended "Phase 0b", ~2 weeks)

1. **Android spike:** MediaProjection → WebRTC → second phone over TURN, plus
   `dispatchGesture` tap round trip. Measure latency and CPU.
2. **iOS spike:** Broadcast Upload Extension running WebRTC 720p for 30 minutes on an
   older device (for example iPhone XR / SE 2nd gen). Measure peak memory.
3. **Network spike:** mobile ↔ mobile across two carriers and Wi-Fi to measure the
   relay ratio and time to connect.

The outcomes are recorded in a short spike report. They change estimates, not architecture.

---

## 10. Decisions needed from you (product owner)

> **Update 2026-12-03:** Items 3 (direct APK), 6 (email + phone OTP) and 8 (free, personal
> use first) are decided. See `07-decisions-log.md` for their consequences.

1. **Accept the iOS scope:** view-only plus annotation assistance, no iPhone remote control.
2. **Attended-only for v1**: is unattended access through OEM SDKs a later track?
3. **Distribution:** Google Play (strongly recommended, avoids "restricted settings"),
   direct APK, or both?
4. **Huawei / non-GMS devices:** support in v1 or not?
5. **Target markets and regions:** where are most users? (This drives TURN/server regions.)
6. **Sign-in methods:** Email OTP + Google + Apple? Phone/SMS OTP?
7. **Backend language preference:** Go (recommended) or TypeScript/Node.js?
8. **Business model:** free, freemium, or subscription? (This affects limits and TURN cost policy.)
