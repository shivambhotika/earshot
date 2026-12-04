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

### D-008: `NothingProtocol` Swift Package & Live `nothing-cli` (2026-12-04)
- **Decision:** Built `macos/NothingProtocol` as a standalone Swift Package (macOS 14+, zero third-party deps, links native `IOBluetooth` + `CoreBluetooth`), referencing verified `0x55 0x60` framing, CRC-16/Modbus, UUID `aeac4a03-dff5-498f-843a-34487cf133eb`, and 20-model capability profiles from `ear-web` and `nothing-x-mac`.
- **Bonus:** Included `nothing-cli` executable target for immediate hardware verification on the user's **CMF Buds** (`status`, `anc`, `anc-tap`, `bass`, `low-latency`, `ring`) plus `MockNothingTransport` for deterministic unit testing and hardware-free UI development.

### D-009: `NothingPilotApp` Native macOS `.app` Bundle & Notch Cockpit (2026-12-04)
- **Decision:** Built `macos/NothingPilotApp` as a native SwiftUI + AppKit `NSPanel` Notch Cockpit packaged into a real signed `.app` bundle (`Nothing Pilot.app` via `scripts/build-app.sh`) with `LSUIElement = true` and `NSBluetoothAlwaysUsageDescription`.
- **Why `.app` bundle:** On macOS 26.x, TCC enforces Bluetooth permissions against the responsible app bundle; a standalone CLI subprocess inherits the parent terminal's TCC identity, whereas `Nothing Pilot.app` gets its own clean Bluetooth permission prompt.
- **Included:** Dormant Notch Pill, Expanded 3-Tab Cockpit (Nothing monochrome/red-dot aesthetic), full Nothing/CMF hardware controls (Battery, ANC/Transparency, Ultra Bass, Dirac/EQ Presets, In-Ear, Low Latency, Find My Buds, A2 ANC Tap test), `MicLockManager` (CoreAudio anti-HFP guard), global shortcuts (`⌥⇧Space`, `⌥⇧A`), and a live CMF Buds Simulator toggle.

---

## Open Items / Blockers
- [x] **GitHub Repo & Issues:** Created private repo `https://github.com/shivambhotika/nothing-pilot`, pushed `main`, and seeded Phase 1–3 GitHub Milestones & Epic Issues.
- [x] **User Device Confirmation:** User has **CMF Buds** on hand for Phase 1 hardware testing.
- [x] **Issue #1 (`[NP-1..4]`):** `NothingProtocol` Swift Package, 20-model Nothing/CMF catalog, RFCOMM + Mock transports, A2 ANC Tap, `nothing-cli`, and 7/7 unit tests passing.
- [x] **Issue #2 (`[NP-5..8]`):** `Nothing Pilot.app` Notch Cockpit, Nothing X controls, `MicLockManager`, global hotkeys, and signed `.app` bundle build script.
- [ ] **Next — Issue #3 (`[NP-9..12]`):** AI Agent Control Engine (local Unix socket/HTTP server, 4-tier Risk Classifier, Command Humanizer, Claude Code hook installer, live Agents tab).

---

## Change Log
- **2026-12-04:** Initialized `nothing-pilot` repo, created `AGENTS.md`, `CONTEXT.md`, and comprehensive 3-phase `SPEC.md`.
- **2026-12-04:** Verified `/opt/homebrew/bin/gh` (needs `gh auth login`), switched issue tracking plan from Linear to GitHub Milestones & Issues (`D-007`).
- **2026-12-04:** Created private GitHub repo `shivambhotika/nothing-pilot`, pushed `main`, and created Phase 1–3 Milestones, labels, and Epic Issues.
- **2026-12-04:** Built `macos/NothingProtocol` (`Frame`, `Commands`, `DeviceCatalog`, `DeviceState`, `BluetoothTransport`, `NothingDeviceClient`, `nothing-cli`, and `NothingProtocolTests`) — 7/7 unit tests passing (`D-008`).
- **2026-12-04:** Built `macos/NothingPilotApp` (`NotchWindowController`, `NotchCockpitView`, `PilotStore`, `MicLockManager`, `NothingTheme`, `build-app.sh`) and packaged `Nothing Pilot.app` (`D-009`).
