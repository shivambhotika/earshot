# CONTEXT.md — Nothing Pilot Living Log

> **Rule:** Update this file for every architectural decision, UX refinement, protocol finding, and implementation milestone.

---

## Current Project Status
- **Phase:** Phase 0 — Specification, Architecture & Project Setup
- **Active Milestone:** Detailed 3-Phase Spec (`SPEC.md`) + Repo/Linear/GitHub initialization
- **Target Platforms:** macOS 14+ (Apple Silicon & Intel), iOS / Android (Phase 3)
- **Dev Environment Verified:** macOS, Xcode 26.6 (`17F113`), `git` configured, `swift` available.

---

## Key Architectural & Product Decisions

### D-001: Project Scope & Name (2026-12-04)
- **Decision:** Combine full Nothing & CMF macOS companion controls (inspired by `nothing-x-mac`, `nothing-x-macos`, `ear-web`) with an Aria-style MacBook Notch AI Agent cockpit and hands-free earbud interaction. Working repo name: `nothing-pilot`.
- **Rationale:** Nothing has no official macOS app, and developers running parallel AI coding agents need ambient awareness + hands-free approvals without context-switching.

### D-002: Bluetooth Transport Strategy (2026-12-04)
- **Decision:** Use **Bluetooth RFCOMM / SPP** (`IOBluetooth`) as the primary control transport for Nothing & CMF devices (`0x55`-framed binary packets, matching `ear-web` / `nada` / `nothing-x-mac`), paired with `CoreBluetooth` / `IOBluetooth` discovery and a strict **Capability Matrix** per device model.
- **Nuance:** RFCOMM is single-client exclusive. The app must detect RFCOMM contention (e.g., when the official Nothing X mobile app is actively connected) and show a clear, non-intrusive status with auto-reconnect backoff.

### D-003: 100% Free & Local TTS Architecture (2026-12-04)
- **Decision:** Two-tier local TTS:
  1. **Default:** macOS built-in `AVSpeechSynthesizer` (0 MB extra bundle, works immediately).
  2. **Optional 1-Click Upgrade:** Local **Kokoro-82M** (Apache 2.0, ~80 MB downloaded on demand via `sherpa-onnx`/MLX) for natural neural voice completely offline and free.
- **Rationale:** App must be free with zero recurring API costs and full privacy for terminal commands/code summaries.

### D-004: Layered Earbud Signaling (A1 + A2 + TTS) (2026-12-04)
- **Decision:** Use layered non-verbal cues before speaking to prevent notification fatigue:
  - **A1 (Spatial Earcons):** Left ear = task done, Right ear = approval needed, Center = error/high-risk.
  - **A2 (Physical ANC Tap):** Optional 1.5s ANC → Transparency pulse as a silent "tap on the shoulder" when focused.
  - **In-Ear Detection:** Automatically suppresses earbud audio and falls back to Notch visual banners when buds are out of ear.

### D-005: Hard Safety Guardrail for Hands-Free Approvals (2026-12-04)
- **Decision:** Introduce a 4-tier Risk Classifier (`Safe`, `Standard`, `Elevated`, `Critical`). Only `Safe` (and optionally user-whitelisted `Standard`) actions may be approved via earbud pinch or voice. `Elevated` and `Critical` actions are strictly screen-only.

### D-006: Presence-Aware Mobile Handoff & Zero-Cost E2EE Transport (2026-12-04)
- **Decision:** Mac and Phone never double-notify. Presence detection (Mac lock/idle + earbud Bluetooth link) hands off alerts to the Mobile Companion when AFK. Pairing uses QR-exchanged `X25519` / `AES-256-GCM` keys (no login/accounts). Transport uses Bonjour local Wi-Fi first, with an E2EE Cloudflare Worker relay (free tier) or optional Tailscale direct tunnel when away from Wi-Fi.

### D-007: Issue Tracking Fallback to GitHub Issues (2026-12-04)
- **Decision:** Linear plugin is unavailable for the user right now, so we will track all 3 phases, epics, and issues (`NP-1`–`NP-28`) via **GitHub Milestones & Issues** (using `/opt/homebrew/bin/gh`) plus `CONTEXT.md`.
- **Rationale:** Zero extra setup once `gh` is re-authenticated, keeps code + commits + issues tightly linked in one place.

---

## Open Items / Blockers
- [x] **GitHub Repo & Issues:** Created private repo `https://github.com/shivambhotika/nothing-pilot`, pushed `main`, and seeded Phase 1–3 GitHub Milestones & Epic Issues.
- [ ] **User Device Confirmation:** Confirm which physical Nothing/CMF device(s) the user has on hand for live Phase 1 hardware testing.

---

## Change Log
- **2026-12-04:** Initialized `nothing-pilot` repo, created `AGENTS.md`, `CONTEXT.md`, and comprehensive 3-phase `SPEC.md`.
- **2026-12-04:** Verified `/opt/homebrew/bin/gh` (needs `gh auth login`), switched issue tracking plan from Linear to GitHub Milestones & Issues (`D-007`).
- **2026-12-04:** Created private GitHub repo `shivambhotika/nothing-pilot`, pushed `main`, and created Phase 1–3 Milestones, labels, and Epic Issues.
