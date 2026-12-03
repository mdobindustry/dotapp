# iOS screen sharing: Broadcast Upload Extension (Phase 5)

Source: `app/ios/MDOBBroadcastExtension/` (`SampleHandler.swift`, `Info.plist`).
**Status: scaffold only. The WebRTC sender (`BroadcastStreamer`) is not implemented yet,
and the Xcode target must be created on a Mac.**

## Xcode setup (on a Mac)
1. Open `app/ios/Runner.xcworkspace` → File › New › Target › **Broadcast Upload Extension**,
   name `MDOBBroadcastExtension`, untick "Include UI Extension".
2. Replace the generated files with the ones in `app/ios/MDOBBroadcastExtension/`.
3. Signing & Capabilities for **both** Runner and the extension:
   - App Groups → `group.com.mdobindustry.remoteaccess`
   - Keychain Sharing → `com.mdobindustry.remoteaccess.shared`
4. Podfile: add the `WebRTC-SDK` pod to the extension target.
5. Main app: write `SharedSession` (session id, server URL, short-lived token, pinned
   controller key) to the App Group before asking the user to start the broadcast, and show
   `RPSystemBroadcastPickerView` with `preferredExtension` set to the extension bundle id.

## Constraints to design for
- Memory limit around 50 MB: downscale to max 1280 px, ≤ 15 fps, hardware H.264.
- The user starts it manually every session. The red indicator is always shown.
- Protected content and secure text fields appear blank.
- `finishBroadcastWithError` ends the broadcast on remote disconnect or revocation.
