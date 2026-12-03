# Android: build & install the APK (direct distribution)

## Build
Requirements: Flutter (stable), Android SDK (**platform 37**, needed by permission_handler; build-tools), JDK 17+.

If Maven Central rate-limits your build (HTTP 429), set an optional mirror that is
checked before Maven Central:
```bash
export MDOB_MAVEN_MIRROR=https://maven-central.storage-download.googleapis.com/maven2/
```

```bash
cd app
flutter pub get
flutter build apk --release --dart-define=MDOB_API_URL=https://api.example.com
# output: app/build/app/outputs/flutter-apk/app-release.apk
```
Smaller per-device files: `flutter build apk --release --split-per-abi`.

Without `--dart-define=MDOB_API_URL` the app asks for the server address on the
sign-in screen (it must be `https://`).

## Release signing (do this once, keep the key safe)
```bash
keytool -genkeypair -v -keystore ~/mdob-release.jks -keyalg RSA -keysize 4096 -validity 10000 -alias mdob
```
Create `app/android/key.properties` (git-ignored):
```
storeFile=/home/you/mdob-release.jks
storePassword=...
keyAlias=mdob
keyPassword=...
```
**Back up the `.jks` file and passwords.** If they are lost, installed apps cannot be
updated, only uninstalled and reinstalled. Without `key.properties` the build is signed
with the debug key (fine for testing only).

Publish the SHA-256 of every APK you share so users can verify it:
```bash
sha256sum app-release.apk
```

## Install on a phone
1. Copy the APK to the phone (USB, Drive, etc.) and open it.
2. Allow "Install unknown apps" for the app you opened it with.
3. Play Protect may show a warning for apps outside the Play Store → "Install anyway".

## One-time setup on the phone that will BE controlled
1. Sign in → Settings › **Permissions & remote control setup**.
2. **Android 13+ (APK install):** Android blocks enabling Accessibility for sideloaded
   apps. Open **App info › ⋮ (top-right) › Allow restricted settings**, confirm with PIN.
   (Some phones show this only after you first try to enable the service.)
3. Enable **Remote control (Accessibility)** → switch on "MDOB Remote Access – remote control".
4. Optional: Notification access, and "Stay reachable in background".
   Xiaomi/Redmi/POCO: also Security app › Autostart › MDOB on. Oppo/Vivo/Realme: allow
   background activity.

## Every session
The phone shows "Allow" for the MDOB request, then Android's own screen-sharing dialog
("Start now"). Both are required by design. During the session a red border and an
**End session** button stay on screen.

## Known platform limits
- Banking / DRM apps (FLAG_SECURE) show as black.
- Android 15+ hides one-time passwords and notification contents in the shared screen.
- Typing replaces/appends text in the focused field; some games and custom keyboards
  may not accept it.
- Remote unlock is intentionally not supported.
