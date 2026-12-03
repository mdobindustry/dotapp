# Database schema

PostgreSQL 16. Source of truth: `backend/internal/db/migrations/0001_init.sql`
(applied automatically at server start, tracked in `schema_migrations`).

**Principle:** only metadata is stored. Screen content, input events, notifications
and files never reach the server.

```mermaid
erDiagram
    users ||--o{ devices : owns
    devices ||--o{ refresh_tokens : has
    devices ||--o{ pairing_requests : "creates (remote)"
    devices ||--o{ trust_grants : "controller / remote"
    trust_grants ||--o{ sessions : authorizes
    users ||--o{ audit_events : logs
    otp_challenges }o--|| users : "email / phone"
```

| Table | Purpose | Sensitive data handling |
|---|---|---|
| `users` | Account (email and/or phone, display name, plan) | Email/phone stored in plain text, needed to sign in |
| `otp_challenges` | Pending sign-in codes | Only the **HMAC-SHA256** of the code (server secret); 10 min expiry; 5 attempts |
| `devices` | Registered device + **public** identity key (P-256 SPKI), capabilities, push token | Private key never leaves the device |
| `refresh_tokens` | Rotating refresh tokens | Only the **SHA-256** hash; reuse detection revokes the family |
| `pairing_requests` | One-time QR/PIN pairing | Secret stored as SHA-256, PIN as HMAC; 5 min; single use; attempt counter |
| `trust_grants` | "Controller X may request sessions to remote Y" | Partial unique index: one active grant per pair; `revoked_at` for history |
| `sessions` | Session lifecycle: requested → active → ended / declined / expired | Who, when, end reason. No content |
| `audit_events` | Append-only security log shown to the owner | Event type, device, IP, small JSON details. No content |

## Retention (recommended)
- `otp_challenges`: delete rows older than 24 h (cron / `pg_cron`).
- `pairing_requests`: delete rows older than 7 days.
- `audit_events`, `sessions`: keep 12 months, then delete or anonymise.
