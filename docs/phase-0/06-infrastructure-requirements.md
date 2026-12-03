# 06 — Estimated Infrastructure Requirements

> These are **planning estimates** from stated assumptions, not measurements. They will
> be replaced with real numbers after the Phase 0b network spike and the beta.

## 1. Assumptions

| Parameter | Value | Note |
|---|---|---|
| Average stream bitrate | **1.5 Mbps** (range 0.5–2.5) | 720p, 15–30 fps, adaptive |
| Data per session-hour | ≈ **0.68 GB** | 1.5 Mbps × 3600 s ÷ 8 |
| Session usage | **2 session-hours per active user per month** | To be validated |
| Sessions needing TURN relay | **30%** (planning; range 15–35%) | Mobile CGNAT pushes it up |
| Peak-to-average concurrency | **3×** | Evening peaks |
| Media through our servers | **TURN only** | P2P sessions use no server bandwidth |

## 2. Load and bandwidth by stage

| Stage | Monthly active users | Session-hours / month | Peak concurrent sessions | Peak relayed sessions | TURN egress / month |
|---|---|---|---|---|---|
| **Beta** | 500 | 1,000 | ~4 | ~2 | **~0.2 TB** |
| **Growth** | 10,000 | 20,000 | ~80 | ~25 | **~4 TB** |
| **Scale** | 100,000 | 200,000 | ~820 | ~250 | **~40 TB** |

At *Scale*, peak relayed throughput ≈ 250 × 1.5 Mbps × 2 (in + out) ≈ **0.75 Gbps**
across all TURN regions. API and signaling traffic is tiny by comparison (kilobytes per session).

## 3. Server sizing

| Component | Beta | Growth | Scale |
|---|---|---|---|
| API + signaling (Go) | 1 small VM (2 vCPU / 4 GB) or 2 containers | 2–3 nodes (2 vCPU / 4 GB) behind LB | 4–8 nodes, autoscaling |
| PostgreSQL | Managed, small (2 vCPU / 4 GB) | Managed, 2 vCPU / 8 GB + replica | 4–8 vCPU / 16–32 GB + replica, PITR |
| Redis | Managed, smallest tier | Managed, 1–2 GB, HA | Managed, HA cluster |
| TURN (coturn) | 1 VM per region, 1 region (or managed TURN) | 2 regions × 1–2 VMs (2–4 vCPU, ≥1 Gbps NIC) | 3–4 regions × 2–4 VMs, anycast/GeoDNS |
| Monitoring | Grafana Cloud free tier / self-hosted | Self-hosted Prometheus+Grafana+Loki | Same, HA |
| Push | APNs + FCM (no cost from providers) | same | same |

## 4. Rough monthly cost (USD, indicative only)

| Item | Beta | Growth | Scale |
|---|---|---|---|
| Compute (API/signaling) | $10–40 | $60–200 | $300–900 |
| PostgreSQL + Redis (managed) | $30–60 | $150–400 | $600–1,500 |
| TURN compute | $10–40 | $80–300 | $500–1,500 |
| TURN bandwidth* | $0–20 | $40–350 | $400–3,500 |
| Monitoring / logs / Sentry | $0–30 | $50–150 | $200–600 |
| Domain, TLS, backups, misc. | $5–20 | $30–80 | $100–300 |
| **Total** | **≈ $55–210** | **≈ $410–1,480** | **≈ $2,100–8,300** |

\* The bandwidth price differs hugely by provider: hyperscalers charge about
$0.05–0.09/GB egress, while VPS/bare-metal providers with included traffic are far cheaper.
**Recommendation:** run TURN on providers with large included traffic, and run the
API/DB on a managed platform.

**One-time / yearly costs:** Apple Developer Program (yearly), Google Play Console
(one-time), external penetration test before public launch (strongly recommended), and
real test devices (about 8–12 phones and tablets, or a device-cloud subscription for some
of the coverage).

## 5. Regions

TURN must be near users, because latency directly affects touch-control feel. Proposed
default: **one region close to your main market + one in Europe or North America**, then
expand based on measured user locations. **Please confirm your target countries.**

## 6. Environments

| Environment | Purpose |
|---|---|
| `dev` | Local Docker Compose (Postgres, Redis, coturn, API, signaling) |
| `staging` | Cloud copy of production at small size, used by TestFlight/internal-track builds |
| `production` | Multi-region TURN, HA database, backups, alerting |
