# 07 — Decisions Log

Product-owner decisions and their technical consequences. Newest first.

---

## D-001 — Distribution: direct APK (no Google Play for now)
**Date:** 2026-12-03 · **Status:** Decided

**Consequences**
- **No Google Play policy declarations are needed** (Accessibility form, foreground-service
  video). The prominent disclosure and consent screens **stay anyway**: they are part of
  our security rules.
- **Android 13+ "Restricted settings":** for a sideloaded APK, Android blocks turning on
  the *Accessibility service* (remote touch) and *Notification access* until the user
  opens *Settings → Apps → MDOB Remote Access → ⋮ → Allow restricted settings*.
  → The app gets a **guided setup screen** with OEM-specific steps (Samsung, Xiaomi, etc.).
- **Install:** the user must allow "Install unknown apps" for the browser or file manager
  used to install the APK. Play Protect may show a warning or scan the app.
- **Android developer verification (re-check before release):** Google announced that
  apps installed on certified Android devices must come from *verified developers*,
  including sideloaded APKs. The rollout started in some countries in 2026 and is
  planned to go global in 2027. Before Phase 9 we must check the current rules and, if
  required, register the signing key and package name `com.mdobindustry.remoteaccess`
  (proposed) in Google's developer verification console.
- **Updates:** there is no Play auto-update. v1: manual install of a new APK.
  Later: an in-app "update available" check that downloads a signed APK and verifies its
  SHA-256 (the user still confirms the install).
- **Signing key:** one release keystore, backed up securely. **If it is lost, existing
  installs cannot be updated**, only uninstalled and reinstalled.
- **Build output in Phase 9:** signed `app-release.apk` (universal) plus per-ABI APKs.
  An AAB is not needed unless Play is added later.

## D-002 — Sign-in: email and phone number (OTP)
**Date:** 2026-12-03 · **Status:** Decided

**Consequences**
- **Email OTP:** a 6-digit code by email (transactional email provider; free tiers exist).
- **Phone OTP:** a 6-digit code by SMS. **SMS costs money per message, and the price
  depends heavily on the country.** We need an SMS provider (for example Twilio Verify,
  Firebase Phone Auth, or a local SMS gateway). SMS-pumping fraud protection: rate limits
  per number/IP/device and country allow-list.
- No passwords are stored. Google/Apple sign-in is not offered, so Apple guideline 4.8
  ("offer Sign in with Apple") does **not** apply.
- **Proposal:** build both, but enable **email first** (zero cost). Switch on phone OTP once
  an SMS provider account is ready.
- Tokens are unchanged: short-lived access token plus a refresh token bound to the
  device key.

## D-003 — Pricing: free, personal use first; upgrade later
**Date:** 2026-12-03 · **Status:** Decided

**Consequences**
- No payments or subscriptions in v1. The code still keeps a `plan` field on the user, so
  limits and paid tiers can be added later without redesign.
- **Infrastructure shrinks to a "Personal" stage:** **one small VPS** (≈ 2 vCPU / 2–4 GB,
  with included traffic) running Docker Compose: API + signaling + PostgreSQL + Redis +
  coturn. **Estimated cost ≈ $5–20/month** plus a domain. The same containers scale to
  the Growth setup later.
- The architecture and security design stay production-grade. Only the deployment size
  changes.

---

## Still open (from feasibility report §10)
1. Accept the iOS scope (view & assist only, no iPhone remote control)?
2. Attended sessions only for v1?
3. Huawei / non-Google-services phones in v1?
4. Country/region of use (for server and TURN location, and SMS provider choice)?
5. Backend language: Go (recommended) or Node.js?
6. **Which devices will be used for personal testing?** (Android models and versions; is an
   iPhone/iPad involved? An iPhone needs a paid Apple Developer membership, because
   free provisioning does not support the broadcast extension's App Groups or push
   notifications, and free installs expire after 7 days.)

---

## D-004 — Defaults chosen to proceed ("step by step khud karte jao")
**Date:** 2026-12-03 · **Status:** Decided by engineering, owner may override

| Open question | Default taken | Why |
|---|---|---|
| iOS scope | View & assist only; no iPhone remote control | Apple platform rule |
| Unattended access | Attended sessions only in v1 | Android 14+ consent per session |
| Huawei / no Google services | Not in v1 | Keeps v1 small; app still works in foreground |
| Region | Configurable (self-hosted server address) | Personal use, owner picks VPS location |
| Backend language | Go | Small, fast, single binary |
| Push notifications (FCM/APNs) | Deferred; realtime WebSocket + polling on app open | Personal use; avoids Firebase setup |
| Media server | None (peer-to-peer WebRTC) | End-to-end encryption, low cost |
| Redis | Deferred; in-memory hub on one node | One VPS; interface ready for Redis |
| State management | Plain `ChangeNotifier` + `InheritedNotifier` instead of Riverpod | Fewer dependencies |
| Native modules | One Flutter plugin `native/mdob_remote_native` with separate `android/` (Kotlin) and `ios/` (Swift) folders, typed bridge via Pigeon | Clear separation, typed API |
