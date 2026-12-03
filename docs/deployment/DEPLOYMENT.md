# Deployment guide (personal server, one VPS)

Cost estimate: ≈ $5–20 / month VPS + a domain. The same setup scales later.

## 1. Requirements
- A VPS with a public IPv4 (Ubuntu 24.04, 2 vCPU, 2–4 GB RAM), Docker + Docker Compose.
- A domain, e.g. `api.example.com`, with an **A record** to the VPS IP.
- Firewall open: TCP 80, 443 (API), UDP+TCP 3478 (STUN/TURN), UDP 49160–49400 (TURN relay).
- Email: SMTP credentials from any transactional email provider (for sign-in codes).
- Optional: Twilio account for SMS codes.

## 2. Install
```bash
git clone https://github.com/mdobindustry/dotapp.git && cd dotapp/infra
cp .env.example .env
nano .env    # fill MDOB_DOMAIN, PUBLIC_IP, secrets, SMTP
```
Generate secrets:
```bash
openssl rand -base64 48
```
Start:
```bash
docker compose up -d --build
```
Check:
```bash
curl https://api.example.com/healthz
```

## 3. Configure the app
On first launch the app asks for the server address: enter `https://api.example.com`.
To bake it into the APK instead:
```bash
flutter build apk --release --dart-define=MDOB_API_URL=https://api.example.com
```

## 4. Operations
- Logs: `docker compose logs -f server`
- Backups (daily cron):
  `docker compose exec -T postgres pg_dump -U mdob mdob | gzip > /backup/mdob-$(date +%F).sql.gz`
- The JWT signing key lives in the `keys` volume — back it up too (losing it only signs
  everyone out).
- Update: `git pull && docker compose up -d --build` (migrations run automatically).

## 5. Local development
```bash
# PostgreSQL running locally with user/password mdob
cd backend && MDOB_DEV_MODE=true go run ./cmd/server      # codes are printed in the log
go test ./...                                              # needs PostgreSQL (MDOB_TEST_DATABASE_URL)
```
On an Android emulator the host machine is `http://10.0.2.2:8080`; on a phone on the
same Wi-Fi use `http://<PC-LAN-IP>:8080` (plain http is allowed only for LAN addresses).

## 6. Not yet verified
`docker compose` was written but **not run** in the build environment (no Docker daemon
there). The Go server binary itself was built and smoke-tested.
