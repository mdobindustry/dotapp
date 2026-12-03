# MDOB Remote Access

**by MDOB INDUSTRY**: a cross-platform app (Android, iPhone, Android tablets, iPad) that
lets people securely view and assist **their own devices** over the internet, with full
remote control where the operating system allows it.

## Current status: Phase 0, Technical Feasibility (awaiting approval)

No application code has been written yet. This is intentional: the project starts with a
complete feasibility and platform-capability analysis.

| # | Document |
|---|---|
| 01 | [Technical feasibility report (Android & iOS)](docs/phase-0/01-technical-feasibility-report.md) |
| 02 | [Feature comparison matrix](docs/phase-0/02-feature-comparison-matrix.md) |
| 03 | [Recommended technology stack](docs/phase-0/03-technology-stack.md) |
| 04 | [System architecture](docs/phase-0/04-architecture.md) |
| 05 | [Development roadmap](docs/phase-0/05-development-roadmap.md) |
| 06 | [Infrastructure requirements](docs/phase-0/06-infrastructure-requirements.md) |
| 07 | [Decisions log](docs/phase-0/07-decisions-log.md) |

## Platform capabilities at a glance

| Controller → Remote | Experience |
|---|---|
| Android/iOS → **Android** | Full remote control: screen, touch, typing, navigation, apps, notifications, files |
| Android/iOS → **iPhone/iPad** | View & assist: view-only screen, annotations, files (iOS does not allow third-party remote control) |

## Core principles

- Remote sessions always need explicit consent and a visible indicator. There is no hidden mode.
- Screen, input, notifications and files are end-to-end encrypted, and servers never store them.
- We never bypass operating-system restrictions.
- A feature is called "working" only after it is tested on real devices.
