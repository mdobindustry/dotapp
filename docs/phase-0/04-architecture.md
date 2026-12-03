# 04 — System Architecture

This is the high-level architecture. The detailed database schema, API specification
and threat model are Phase 1 deliverables.

## 1. System context

```mermaid
flowchart LR
    subgraph C[Controller device]
      CUI[Flutter UI<br/>viewer + controls]
      CRTC[WebRTC peer]
    end
    subgraph R[Remote device]
      RUI[Flutter UI<br/>approval + indicators]
      RNAT[Native module<br/>Android: MediaProjection + Accessibility<br/>iOS: Broadcast Extension]
      RRTC[WebRTC peer]
    end
    subgraph Cloud[MDOB Cloud]
      API[REST API<br/>auth, devices, pairing, audit]
      SIG[Signaling service<br/>WebSocket]
      DB[(PostgreSQL)]
      RDS[(Redis<br/>presence, pub/sub)]
      PUSH[Push gateway<br/>APNs / FCM]
      TURN[STUN/TURN<br/>coturn, multi-region]
    end
    CUI --> API
    RUI --> API
    CRTC <-->|signed SDP/ICE| SIG
    RRTC <-->|signed SDP/ICE| SIG
    API --- DB
    SIG --- RDS
    API --- RDS
    API --> PUSH
    PUSH -.wake / request.-> R
    CRTC <==>|E2E encrypted media + data<br/>direct P2P or via TURN| RRTC
    CRTC -.-> TURN
    RRTC -.-> TURN
```

**Key principle:** the cloud *coordinates* sessions but **never sees screen content,
input events, notifications or files.** Those travel only on the end-to-end-encrypted
WebRTC connection.

## 2. Mobile app layers

```mermaid
flowchart TB
    UI[Presentation<br/>Flutter widgets, MDOB design system] --> APP[Application<br/>Riverpod controllers, use cases]
    APP --> DOM[Domain<br/>entities, policies, capability model]
    APP --> DATA[Data<br/>API client, local DB, secure storage]
    APP --> RTC[Realtime<br/>signaling client, WebRTC, data-channel protocol]
    RTC --> BR[Platform bridge - Pigeon]
    BR --> AND[mdob_remote_android - Kotlin<br/>CaptureService, InputAccessibilityService,<br/>NotificationRelayService, KeyManager]
    BR --> IOS[mdob_remote_ios - Swift<br/>BroadcastCoordinator, KeyManager, PushHandler]
    IOS --> EXT[MDOBBroadcastExtension<br/>RPBroadcastSampleHandler + mini WebRTC peer]
```

- **Capability model** (Domain): each device reports a capability set
  (`screen_share`, `remote_input`, `notifications`, `files`, `annotations`…), based on
  platform and granted permissions. The UI only shows controls that the remote device
  actually supports.
- Android and iOS native code live in **separate, clearly named modules** behind one
  Dart interface (`RemoteHostPlatform`).

## 3. Data-channel protocol (over WebRTC, E2E encrypted)

| Channel | Mode | Content |
|---|---|---|
| `control` | reliable, ordered | Input events: `tap{x,y}`, `gesture{strokes[]}`, `key/text`, `nav{back,home,recents}`, `launch{package}`, `lock`. Coordinates are **normalized 0..1** to the shared frame, so they work at any resolution or orientation. |
| `meta` | reliable, ordered | Device status (battery, network, rotation), quality stats, notifications (if enabled), annotations, chat. |
| `file` | reliable, ordered, flow-controlled | File offers/accept, 64 KiB chunks, SHA-256 per file, resumable checkpoints. |

Messages are CBOR- or Protobuf-encoded with a version field. **The Remote Device
enforces the policy:** it drops any input type the owner has not allowed, even if a
Controller sends it.

## 4. Key flows

### 4.1 Pairing (QR or PIN)

```mermaid
sequenceDiagram
    participant R as Remote device
    participant S as MDOB API
    participant C as Controller
    R->>S: POST /pairings (device pubkey) 
    S-->>R: pairing_id + one-time secret (expires 5 min)
    R->>R: Show QR {pairing_id, secret, pubkey fingerprint} + 8-digit PIN
    C->>C: Scan QR (or type PIN)
    C->>S: POST /pairings/{id}/claim (controller pubkey, proof)
    S-->>R: push/WebSocket: "Controller X wants to pair"
    R->>R: Owner sees controller name + 6-digit verification code (SAS)
    C->>C: Shows the same 6-digit code
    R->>S: Approve (signed with device key)
    S-->>C: Paired. Each side pins the other's public key.
```

- The QR code and PIN are **single-use**, expire in 5 minutes and are rate-limited
  (PIN brute-force lockout).
- The **SAS code comparison** protects against a compromised server substituting keys.
- Trust is **directional**: "C may request sessions to R". The owner of R can revoke it
  at any time.

### 4.2 Starting a session

```mermaid
sequenceDiagram
    participant C as Controller
    participant S as Signaling/API
    participant R as Remote device
    C->>S: session.request(R, requested capabilities)
    S->>R: Push (APNs/FCM) + WebSocket if online
    R->>R: Owner approves in MDOB (or trusted pre-approval policy)
    R->>R: OS consent: Android "Start now" / iOS start broadcast
    R->>S: session.accept
    C->>S: SDP offer (DTLS fingerprint signed by C's device key)
    S->>R: relay offer
    R->>R: Verify signature against pinned key
    R->>S: SDP answer (signed by R's device key)
    S->>C: relay answer, C verifies
    C-->>R: ICE (direct / STUN / TURN) → DTLS handshake → E2E media + data
    Note over R: Persistent indicator + emergency disconnect visible all session
    R->>S: session.ended (reason) → audit log
```

## 5. Security architecture (summary)

| Layer | Control |
|---|---|
| Device identity | A P-256 keypair is generated in hardware (Keystore / Secure Enclave) and never leaves the device. The public key is registered with the server. |
| User authentication | OIDC (Apple, Google) / email OTP → short-lived ES256 access JWT plus a rotating refresh token. Refresh requires a signature from the device key (stolen tokens are useless on another device). |
| Transport | TLS 1.3 for API and signaling, certificate pinning (with a backup pin) in the app. |
| Session E2E | DTLS-SRTP. Fingerprints are signed by device identity keys and verified against keys pinned at pairing. |
| Authorization | Server checks trust relationship plus owner policy. The **Remote Device re-checks locally** (it never trusts the server alone). |
| Consent | Our approval + OS consent + always-visible indicator + emergency stop. |
| Audit | Append-only `session_events`: actor, device, time, capabilities used, end reason. Visible to the owner. Never contains content. |
| Abuse prevention | No hidden mode. Pairing needs physical access to the remote device. "Who has access" screen. Periodic reminder notifications for active trust grants. Report-abuse flow. |
| Secrets | TURN credentials are short-lived (HMAC, TTL ≈ 10 min). APNs/FCM keys live in a cloud secret manager. |

## 6. Data model (outline — full schema in Phase 1)

| Table | Purpose (key columns) |
|---|---|
| `users` | id, email, display_name, created_at, status |
| `identities` | user_id, provider (apple/google/email), provider_subject |
| `devices` | id (UUID), user_id, platform, model, os_version, app_version, public_key, capabilities (jsonb), last_seen_at, revoked_at |
| `push_tokens` | device_id, provider (apns/fcm), token, updated_at |
| `refresh_tokens` | id, device_id, hash, expires_at, rotated_from, revoked_at |
| `pairing_requests` | id, remote_device_id, secret_hash, pin_hash, expires_at, attempts, claimed_by_device_id, status |
| `trust_grants` | id, controller_device_id, remote_device_id, granted_capabilities, pre_approval_policy, created_at, revoked_at |
| `sessions` | id, controller_device_id, remote_device_id, status, started_at, ended_at, end_reason, relay_used, bytes_estimate |
| `session_events` | id, session_id, type, actor_device_id, at, details (no content) — append-only |
| `audit_log` | security events: logins, pairings, revocations, failed PIN attempts |

## 7. Scalability and availability

- API and signaling nodes are **stateless**. Session routing and presence live in Redis.
  Nodes scale horizontally behind a load balancer (WebSocket sticky routing is not
  required thanks to pub/sub).
- TURN runs in **at least 2 regions near users**. Clients get a list and ICE picks the
  best one.
- PostgreSQL uses a managed primary plus replica with point-in-time recovery.
- Target SLOs (proposal): API 99.9%, session connect success ≥ 97%, median connect time
  < 3 s (excluding the human consent step), control input latency < 150 ms p50 on a
  direct path.
