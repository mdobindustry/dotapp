# Developer browser preview

Runs the **real app UI against the real server** in a desktop browser, so the sign-in,
pairing, approval, settings and logs flows can be clicked through without a phone.

It is **not** a product target and is not a substitute for device testing:
- The device key is a WebCrypto key in localStorage (`lib/preview/web_device_key.dart`),
  not Android Keystore / Secure Enclave.
- Screen sharing, remote touch, notifications and files need a real phone.
- The browser registers as a view-only device ("Browser preview").

## Run
```bash
# server (dev mode prints OTP codes to its log)
MDOB_DEV_MODE=true MDOB_WS_ORIGINS=localhost:* go run ./backend/cmd/server
# app
cd app && flutter run -d chrome -t lib/main_preview.dart
```
Sign in with server address `http://localhost:8080`. The browser blocks cross-origin API
calls unless the page and API share an origin; for local demos run Chrome with
`--disable-web-security` (separate profile) or put both behind one reverse proxy.
`MDOB_WS_ORIGINS` must stay **empty in production**.

## Result (2026-12-03, two browser "phones" against a local server)
| Flow | Result |
|---|---|
| Email OTP sign-in, device registration | ✅ |
| Pairing by PIN, same 6-digit code on both sides, approve | ✅ |
| Realtime online status | ✅ |
| Session request → approval dialog → decline reaches controller | ✅ |
| Settings, dark theme, trusted devices, session history, security log | ✅ |

![pairing](../screenshots/preview-1-pairing.png)
![session](../screenshots/preview-2-session.png)
![settings](../screenshots/preview-3-settings.png)
