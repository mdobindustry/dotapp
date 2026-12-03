# iOS / iPadOS: build, TestFlight and App Store

> Requires a Mac with Xcode and a paid **Apple Developer Program** membership.
> Nothing on iOS has been built or tested yet (the build environment is Linux).

## What the iOS app does
- **Controller (full):** sign in, pair, view and control **Android** devices, send files.
- **Remote (view & assist):** screen sharing through the ReplayKit Broadcast Extension —
  view only. Apple does not allow remote touch/typing on iPhone/iPad.

## Build
```bash
cd app
flutter pub get
cd ios && pod install && cd ..
flutter build ipa --release --dart-define=MDOB_API_URL=https://api.example.com
```
Open `ios/Runner.xcworkspace` in Xcode once to set your Team (Signing & Capabilities)
for the Runner target (bundle id `com.mdobindustry.remoteaccess`).

## TestFlight
1. App Store Connect → My Apps → **+** → new app, bundle id `com.mdobindustry.remoteaccess`.
2. Upload: Xcode Organizer → Distribute App → App Store Connect, or
   `xcrun altool --upload-app -f build/ios/ipa/*.ipa -t ios -u <apple-id> -p <app-specific-password>`.
3. Fill in Export Compliance (Info.plist already declares `ITSAppUsesNonExemptEncryption = false`
   for standard encryption; confirm this with your legal advice).
4. Add internal testers → install via the TestFlight app.

## App Review notes (paste into "Notes for reviewer")
- The app connects the user's **own paired devices**. Each session requires approval on
  the shared device, and iOS shows its screen-recording indicator.
- iPhone/iPad can **view** a shared screen and **control Android** devices only. The app
  does not claim to control iPhones.
- Provide a demo account + a test server URL, and a short video of pairing and a session.

## Broadcast extension
See `BROADCAST_EXTENSION.md`.
