# AGENTS.md — Nothing Pilot

Instructions for AI coding agents working in this repository.

## Project Overview
**Nothing Pilot** is a free, open-source macOS Notch + Audio Copilot that unifies:
1. **Full Nothing & CMF Audio Hardware Control** (native Bluetooth RFCOMM/SPP + BLE controller covering the entire Nothing and CMF lineup).
2. **Ambient AI Agent Cockpit** (Aria-inspired MacBook Notch UI + hands-free earbud signaling, local/free TTS briefings, pinch-to-approve, and voice steering for Claude Code, Codex, Cursor, and MCP agents).
3. **Mobile AFK Companion** (presence-aware handoff to iOS/Android with E2EE pairing, Dynamic Island/Live Activities, Lock Screen approvals, and away-from-desk earbud TTS).

The canonical product and engineering specification lives in [`SPEC.md`](./SPEC.md).

---

## Mandatory Working Rules

### 1. Keep `CONTEXT.md` Updated on Every Decision & Change
- **Before** starting any new task, read `CONTEXT.md` to understand current state, decisions, and active milestones.
- **After** making any architectural decision, UX/UI change, protocol discovery, or code milestone, **append/update `CONTEXT.md`** in the same commit.
- Record *what* changed, *why* it was chosen, and any tradeoffs or open questions.

### 2. Git Discipline
- Keep commits small, atomic, and meaningful.
- Use Conventional Commits:
  - `docs:` documentation, spec, context updates
  - `feat(ble):`, `feat(notch):`, `feat(agents):`, `feat(tts):`, `feat(mobile):`
  - `fix(...):`, `refactor(...):`, `test(...):`, `chore(...):`
- Never commit secrets, API keys, certificates, or user-specific paths.
- Commit and push regularly once the GitHub remote is configured.

### 3. Linear Project Tracking
- Every milestone and feature maps to a Linear Epic/Issue under the **Nothing Pilot** project.
- Reference Linear issue IDs (e.g., `NP-12`) in commit messages and `CONTEXT.md` entries once Linear is connected.
- Keep issue statuses accurate (`Todo` → `In Progress` → `In Review` → `Done`).

### 4. Safety & UX Non-Negotiables
- **Free & Local First:** Core features (especially TTS and STT) must work 100% locally and for \$0. Never introduce mandatory paid API dependencies.
- **Hard Approval Safety Guardrails:** High-risk/destructive agent actions (`rm -rf`, `git push --force`, DB drops, prod deploys, credential access, unknown shell pipes) must **NEVER** be approvable via earbud pinch or voice. They must always require explicit visual confirmation on screen (Mac Notch or Phone).
- **Zero Notification Fatigue:** Always respect focus modes, In-Ear Detection, presence handoff (Mac vs. Phone never double-notify), and smart batching.
- **Hardware Safety:** Never send undocumented/guessed firmware-write or factory-reset RFCOMM opcodes to Nothing/CMF devices. Only use verified read/control opcodes with explicit per-model capability gating.
- **Non-Intrusive Defaults:** Pilot must not change system-wide or third-party state by default (audio devices, other apps' approval flows, bud settings, or sound on every event). Anything that does must be opt-in, explained in one plain sentence where it's turned on, and reversible.

---

## Tech Stack & Repository Layout (Planned)
```
nothing-pilot/
├── AGENTS.md              # Agent operating rules (this file)
├── CONTEXT.md             # Living decision & change log
├── SPEC.md                # Full 3-phase product & technical spec
├── macos/                 # Native Swift / SwiftUI macOS Notch app (macOS 14+)
│   ├── NothingProtocol/   # Swift Package: Nothing & CMF RFCOMM/BLE engine + device registry
│   ├── AgentBridge/       # Local Unix socket/HTTP server, Claude/Codex/MCP adapters, risk engine
│   ├── AudioEngine/       # Spatial earcons, AVSpeechSynthesizer + Kokoro local TTS, ducking
│   └── NothingPilotApp/   # Notch UI, Menu Bar, Settings, Hotkeys, Mic-Lock
├── relay/                 # Phase 3: Lightweight E2EE Cloudflare Worker relay (zero-knowledge)
├── mobile/                # Phase 3: iOS (SwiftUI + ActivityKit) / Android companion
└── tools/                 # Agent hook installers (Claude Code, Codex, MCP bridge)
```

## Coding Standards
- **Swift (macOS / iOS):** Swift 6 concurrency (`async/await`, `actor` for Bluetooth transport and Agent Queue state), strict separation between protocol bytes (`NothingProtocol`) and UI (`NothingPilotApp`).
- **Testing:** Unit test every RFCOMM packet encoder/decoder, risk classifier rule, approval state machine transition, and command humanizer rule before testing on physical hardware.
- **No Unnecessary Dependencies:** Prefer Apple native frameworks (`IOBluetooth`, `CoreBluetooth`, `AVFoundation`, `MediaPlayer`, `CoreAudio`, `CryptoKit`, `Network`) before adding third-party packages.
