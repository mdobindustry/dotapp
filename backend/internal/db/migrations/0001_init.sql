-- MDOB Remote Access — initial schema.
-- Principle: the server stores metadata only. Screen content, input events,
-- notifications and files never touch the database.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE users (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email         TEXT UNIQUE,
    phone         TEXT UNIQUE,
    display_name  TEXT NOT NULL DEFAULT '',
    plan          TEXT NOT NULL DEFAULT 'free',
    status        TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended', 'deleted')),
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT users_has_identity CHECK (email IS NOT NULL OR phone IS NOT NULL)
);

-- One-time codes for email / SMS sign-in. Only an HMAC of the code is stored.
CREATE TABLE otp_challenges (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    channel      TEXT NOT NULL CHECK (channel IN ('email', 'phone')),
    destination  TEXT NOT NULL,
    code_hash    BYTEA NOT NULL,
    attempts     INT NOT NULL DEFAULT 0,
    expires_at   TIMESTAMPTZ NOT NULL,
    consumed_at  TIMESTAMPTZ,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX otp_challenges_destination_idx ON otp_challenges (destination, created_at DESC);

CREATE TABLE devices (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id       UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name          TEXT NOT NULL,
    platform      TEXT NOT NULL CHECK (platform IN ('android', 'ios')),
    model         TEXT NOT NULL DEFAULT '',
    os_version    TEXT NOT NULL DEFAULT '',
    app_version   TEXT NOT NULL DEFAULT '',
    -- P-256 public key, SubjectPublicKeyInfo DER. The private key never leaves the device.
    public_key    BYTEA NOT NULL UNIQUE,
    capabilities  JSONB NOT NULL DEFAULT '[]'::jsonb,
    push_provider TEXT CHECK (push_provider IN ('fcm', 'apns')),
    push_token    TEXT,
    last_seen_at  TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    revoked_at    TIMESTAMPTZ
);
CREATE INDEX devices_user_idx ON devices (user_id);

-- Opaque refresh tokens (only SHA-256 hash stored), rotated on every use.
CREATE TABLE refresh_tokens (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    device_id    UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    token_hash   BYTEA NOT NULL UNIQUE,
    expires_at   TIMESTAMPTZ NOT NULL,
    rotated_at   TIMESTAMPTZ,
    revoked_at   TIMESTAMPTZ,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX refresh_tokens_device_idx ON refresh_tokens (device_id);

CREATE TABLE pairing_requests (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    remote_device_id      UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    secret_hash           BYTEA NOT NULL,
    pin_hash              BYTEA NOT NULL UNIQUE,
    status                TEXT NOT NULL DEFAULT 'pending'
                          CHECK (status IN ('pending', 'claimed', 'approved', 'rejected', 'expired')),
    controller_device_id  UUID REFERENCES devices(id) ON DELETE CASCADE,
    claim_attempts        INT NOT NULL DEFAULT 0,
    expires_at            TIMESTAMPTZ NOT NULL,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    decided_at            TIMESTAMPTZ
);

-- "controller_device_id may request sessions to remote_device_id".
CREATE TABLE trust_grants (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    controller_device_id  UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    remote_device_id      UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    capabilities          JSONB NOT NULL DEFAULT '["screen","input","files","notifications"]'::jsonb,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    revoked_at            TIMESTAMPTZ,
    revoked_by_device_id  UUID REFERENCES devices(id) ON DELETE SET NULL
);
CREATE UNIQUE INDEX trust_grants_active_uniq
    ON trust_grants (controller_device_id, remote_device_id) WHERE revoked_at IS NULL;

CREATE TABLE sessions (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    trust_grant_id        UUID NOT NULL REFERENCES trust_grants(id) ON DELETE CASCADE,
    controller_device_id  UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    remote_device_id      UUID NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    status                TEXT NOT NULL DEFAULT 'requested'
                          CHECK (status IN ('requested', 'active', 'declined', 'ended', 'expired')),
    requested_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    started_at            TIMESTAMPTZ,
    ended_at              TIMESTAMPTZ,
    end_reason            TEXT,
    ended_by_device_id    UUID REFERENCES devices(id) ON DELETE SET NULL
);
CREATE INDEX sessions_remote_idx ON sessions (remote_device_id, requested_at DESC);
CREATE INDEX sessions_controller_idx ON sessions (controller_device_id, requested_at DESC);

-- Append-only security / access log. Never contains user content.
CREATE TABLE audit_events (
    id          BIGSERIAL PRIMARY KEY,
    user_id     UUID REFERENCES users(id) ON DELETE CASCADE,
    device_id   UUID REFERENCES devices(id) ON DELETE SET NULL,
    type        TEXT NOT NULL,
    details     JSONB NOT NULL DEFAULT '{}'::jsonb,
    ip          TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX audit_events_user_idx ON audit_events (user_id, created_at DESC);
