# 02 — Feature Comparison Matrix

**Legend**

| Symbol | Meaning |
|---|---|
| ✅ | Possible with official public APIs |
| ⚠️ | Possible with conditions or limits (see notes) |
| ❌ | Not possible with official APIs. **Will not be implemented.** |
| 🔜 | Possible, but proposed for after v1 |

All entries are *documented* capabilities. **None are verified on real devices yet.**
The status moves to "Verified" in the Phase 8 testing report.

---

## A. Capabilities by device role

| # | Feature | Android as **Remote** | iOS/iPadOS as **Remote** | Android as **Controller** | iOS/iPadOS as **Controller** |
|---|---|---|---|---|---|
| 1 | Live screen sharing (whole screen) | ⚠️ ¹ | ⚠️ ² | — | — |
| 2 | View remote screen | — | — | ✅ | ✅ |
| 3 | Remote tap / long-press | ✅ ³ | ❌ | ✅ send | ✅ send |
| 4 | Remote swipe / scroll / pinch | ✅ ³ | ❌ | ✅ send | ✅ send |
| 5 | Remote typing | ⚠️ ⁴ | ❌ | ✅ send | ✅ send (incl. hardware keyboard) |
| 6 | Back / Home / Recents buttons | ✅ ³ | ❌ | ✅ send | ✅ send |
| 7 | Open installed apps remotely | ✅ ⁵ | ❌ | ✅ send | ✅ send |
| 8 | Remote "lock screen now" | ✅ (API 28+) | ❌ | ✅ send | ✅ send |
| 9 | Remote unlock | ❌ by design | ❌ | — | — |
| 10 | View notifications (opt-in) | ⚠️ ⁶ | ❌ | ✅ view | ✅ view |
| 11 | Send files to the other device | ✅ | ✅ (foreground) | ✅ | ✅ (foreground) |
| 12 | Receive files | ✅ (Downloads) | ✅ (Files app) | ✅ | ✅ |
| 13 | Browse the remote file system | ❌ by design ⁷ | ❌ | — | — |
| 14 | Pointer / annotation overlay | ✅ (accessibility overlay) | ⚠️ in-app only ⁸ | ✅ send | ✅ send |
| 15 | Connection and device status (battery, network, OS, quality) | ✅ | ✅ | ✅ view | ✅ view |
| 16 | Remote disconnect | ✅ | ✅ | ✅ | ✅ |
| 17 | Emergency disconnect on the remote device | ✅ overlay + notification | ✅ system indicator + app | — | — |
| 18 | Receive session request in the background | ⚠️ FCM ⁹ | ⚠️ APNs, user must open app | — | — |
| 19 | Unattended access (nobody at the device) | ❌ (stock, Android 14+) ¹⁰ | ❌ | — | — |
| 20 | System audio sharing | 🔜 (API 29+) | 🔜 (ReplayKit app audio) | — | — |
| 21 | Voice chat during session | 🔜 mic permission + indicator | 🔜 | 🔜 | 🔜 |
| 22 | Clipboard sync | 🔜 (only while foreground on Android 10+) | 🔜 (paste prompt) | 🔜 | 🔜 |

### Notes

1. **Android screen sharing:** the user taps the system "Start now" dialog **every session**
   (Android 14+). The user may choose a single app instead of the whole screen.
   `FLAG_SECURE` windows appear black. Android 15+ hides OTPs and notification content in
   the shared screen.
2. **iOS screen sharing:** the user starts the ReplayKit broadcast **by hand every session**
   from the picker or Control Center. A red indicator is always visible. The extension
   has a tight memory limit.
3. Requires the **MDOB Accessibility Service**, enabled by the user in Settings. Sideloaded
   APKs on Android 13+ must also "Allow restricted settings".
4. Text is set for the focused field (`ACTION_SET_TEXT`), not keystroke by keystroke. Games
   and custom-drawn inputs may not accept it.
5. Only apps with a launcher icon. Background-launch rules apply (an accessibility-bound
   app is exempt; fallback: tap the icon).
6. The user grants Notification Access. Notifications are forwarded only during an active
   session and are never stored on servers. Android 15+ redacts sensitive content.
7. Rejected to respect the privacy rules and to avoid the `MANAGE_EXTERNAL_STORAGE`
   permission. Each side picks the files to send.
8. Annotations appear inside the MDOB app. A floating Picture-in-Picture version is
   **optional** and needs App Review validation.
9. OEM battery savers may delay delivery. A guided whitelist setup is provided. Devices
   without Google services need a separate decision.
10. Possible only through OEM partner SDKs (for example Samsung Knox) or system-privileged
    builds. This is a separate future track.

---

## B. Platform-pair matrix (what the user experiences)

| Controller ↓ / Remote → | **Android phone/tablet** | **iPhone / iPad** |
|---|---|---|
| **Android phone/tablet** | **Full remote control:** view + touch + type + nav buttons + open apps + notifications + files | **Remote view & assist:** view-only screen, annotations, files, chat |
| **iPhone / iPad** | **Full remote control:** same as Android → Android (touch is translated to Android gestures) | **Remote view & assist:** view-only screen, annotations, files, chat |

The app shows a **capability badge** on every device card ("Full control" or "View &
assist"), so users know before they connect.

---

## C. Supported OS versions (proposed)

| Platform | Minimum | Rationale |
|---|---|---|
| Android | 8.0 (API 26) | Needs `dispatchGesture` (API 24+). API 26 gives notification channels and a stable foreground-service model, and covers about 95%+ of active devices (re-check). |
| iOS / iPadOS | 15.0 | Mature ReplayKit extension behaviour, PiP video-call API (optional), modern Flutter support. Re-check against Flutter's current minimum. |
