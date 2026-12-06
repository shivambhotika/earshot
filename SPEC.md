# Nothing Pilot — Product & Engineering Specification (Historical Pre-1.0)

> [!NOTE]
> **Historical Design Spec:** This document was the original pre-1.0 design spec written under the working name *Nothing Pilot*. Several early ideas mentioned here — including a native iOS app and a cloud relay — were **intentionally not shipped**. **Earshot** is strictly local-first (macOS app + CLI + Android companion + local iPhone web app). For what actually shipped, see [README.md](README.md), [SECURITY.md](SECURITY.md), and [CHANGELOG.md](CHANGELOG.md).

> **Vision:** A free, open-source macOS Notch & Ambient Audio Cockpit that brings full **Nothing & CMF** earbud/headphone control to Mac—and fuses it with an **Aria-style AI Agent Control Center** across your **Mac**, **Earbuds**, and **Phone**.

---

## Table of Contents
1. [Product Principles](#1-product-principles)
2. [Nothing & CMF Hardware Ecosystem & Protocol](#2-nothing--cmf-hardware-ecosystem--protocol)
3. [AI Agent Control Engine (The Nuances)](#3-ai-agent-control-engine-the-nuances)
4. [Mac Experience (UI & UX Deep Dive)](#4-mac-experience-ui--ux-deep-dive)
5. [Earbuds Experience (UI & UX Deep Dive)](#5-earbuds-experience-ui--ux-deep-dive)
6. [Phone Experience (UI & UX Deep Dive)](#6-phone-experience-ui--ux-deep-dive)
7. [Three-Phase Implementation Roadmap & Linear Plan](#7-three-phase-implementation-roadmap--linear-plan)

---

## 1. Product Principles

1. **Ambient, Not Interruptive:** Developers running 2–5 parallel AI agents shouldn't drown in notifications. Communicate urgency through *layers*—peripheral Notch glance → stereo earcon → physical ANC tap → concise spoken brief → full screen diff.
2. **100% Free, Local, and Private:** Zero mandatory cloud APIs. TTS, STT, risk classification, and Bluetooth control run locally on-device. Mobile relay (when away from Wi-Fi) is end-to-end encrypted (`AES-256-GCM`) with zero-knowledge servers.
3. **Safety Before Convenience:** Hands-free earbud approvals are magical for `npm test` and file reads, and dangerous for `rm -rf` or `git push --force`. Risk guardrails are hard-coded and non-bypassable for destructive actions.
4. **Nothing Design DNA:** Crisp monochrome palette (`#0A0A0A` obsidian, `#F5F5F5` matte white, `#D71921` Nothing Red accent), dot-matrix typography (`Ndot` / pixel accents) paired with clean SF Mono / SF Pro for readability, tactile micro-animations, and purposeful sound design.
5. **Single-Surface Presence:** Your Mac, Earbuds, and Phone act as *one coordinated system*—never pinging you twice for the same event.

---

## 2. Nothing & CMF Hardware Ecosystem & Protocol

### 2.1 Complete Supported Device Lineup & Capability Matrix
Instead of hardcoding per-device UI branches, every Nothing and CMF product registers a `DeviceProfile` with explicit capability flags. The UI dynamically adapts to what the connected hardware supports.

| Brand | Model | Form Factor | ANC Modes | EQ / Bass | Special Hardware Features |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Nothing** | Ear (1) | TWS | Low / High / Trans / Off | Presets | In-Ear Detection, Gestures, Find My Buds |
| **Nothing** | Ear (2) | TWS | Low / Mid / High / Adaptive / Trans / Off | 3-band + Advanced EQ + Personal Sound | Dual Connection, Low Latency, LHDC, In-Ear, Gestures |
| **Nothing** | Ear (2024) | TWS | Low / Mid / High / Adaptive / Trans / Off | 3-band + Advanced 8-band + Bass Enhance (1–5) | Dual Connection, Low Latency, LDAC/LHDC, In-Ear, Pinch Gestures |
| **Nothing** | Ear (3) | TWS | Low / Mid / High / Adaptive / Trans / Off | 3-band + Advanced + Bass Enhance | Dual Connection, Low Latency, In-Ear, Pinch Gestures |
| **Nothing** | Ear (a) | TWS | Low / Mid / High / Adaptive / Trans / Off | 3-band + Bass Enhance (1–5) | Dual Connection, Low Latency, LDAC, In-Ear, Pinch Gestures |
| **Nothing** | Ear (stick) | Half-in-ear | *(None)* | 3-band | In-Ear Detection, Low Latency, Pinch Gestures |
| **Nothing** | Ear (open) | Open-ear | *(None)* | 3-band | Dual Connection, Low Latency, Pinch Gestures |
| **Nothing** | Headphone (1) | Over-ear | Low / Mid / High / Adaptive / Trans / Off | 3-band + Advanced + Bass Enhance | Spatial Audio, Dual Connection, Low Latency, Physical Roller/Paddle |
| **Nothing** | Headphone (a) | Over-ear | ANC / Trans / Off | 3-band + Bass Enhance | Dual Connection, Low Latency |
| **CMF** | Buds | TWS | On / Trans / Off | 3-band + Ultra Bass (1–5) | Dual Connection, Low Latency, In-Ear, Tap Gestures |
| **CMF** | Buds Pro | TWS | On / Trans / Off | 3-band + Ultra Bass (1–5) | Low Latency, In-Ear, Tap Gestures |
| **CMF** | Buds Pro 2 | TWS | Low / Mid / High / Adaptive / Trans / Off | 3-band + Ultra Bass (1–5) + Spatial Audio | **Case Smart Dial** (rotate/press/double-press/hold), Dual Connection, LDAC |
| **CMF** | Buds 2 / 2 Plus / 2a | TWS | Multi-level / Adaptive / Trans / Off | 3-band + Ultra Bass (1–5) | Dual Connection, Low Latency, In-Ear |
| **CMF** | Neckband Pro | Neckband | Low / Mid / High / Adaptive / Trans / Off | 3-band + Ultra Bass (1–5) | **Physical Smart Dial**, Magnetic Play/Pause, Dual Connection |
| **CMF** | Headphone Pro | Over-ear | Multi-level / Trans / Off | 3-band + Ultra Bass | Dual Connection, Low Latency |

> **Extensibility:** Unknown/future Nothing or CMF Bluetooth MAC OUIs or Fast Pair Model IDs fall back to a **Generic Nothing/CMF Profile** (battery + basic ANC + EQ) with a built-in "Protocol Inspector" debug drawer so users can log packets and contribute new models cleanly.

### 2.2 Bluetooth Transport & Protocol Architecture
Based on the community-verified `ear-web`, `nothing-x-mac`, `nothing-x-macos`, and `nada`/`nothingctl` specifications:

- **Primary Transport:** **Bluetooth RFCOMM / SPP** via macOS `IOBluetooth` (`IOBluetoothDevice` → `openRFCOMMChannelSync/Async` on the Nothing SPP UUID / channel).
- **Discovery & Metadata:** `IOBluetooth` paired-device enumeration + `CoreBluetooth` BLE scan (for Fast Pair model IDs, RSSI proximity estimation, and case-open detection).
- **Packet Framing (`0x55` Protocol):**
  - Header sync byte `0x55`, version/flags, 2-byte command opcode, payload length, payload bytes, and CRC-16 checksum.
  - Supports both **Request/Response** (set ANC, set EQ, read battery, trigger Find My Buds) and **Unsolicited Push Notifications** (bud inserted/removed, battery changed, physical gesture switched ANC, case opened/closed).
- **RFCOMM Exclusivity Handling (Critical Nuance):**
  - Because RFCOMM allows only **one active serial client at a time**, if the user opens the official Nothing X app on their phone while connected via Dual Connection, the Mac's RFCOMM channel may be refused or dropped.
  - **UX Solution:** Never crash or spin-loop. Show a subtle amber badge (`RFCOMM in use by phone`) with exponential backoff reconnect (2s → 5s → 15s) and a one-click `Reconnect` button. Meanwhile, **audio, spatial earcons, TTS, and media-remote pinch approvals continue working normally** because A2DP/AVRCP are unaffected!

---

## 3. AI Agent Control Engine (The Nuances)

Managing multiple concurrent AI coding agents is *not* a simple notification feed. Here are the real-world nuances we must engineer for:

### 3.1 Multi-Agent Concurrency & Priority Queue
When you have 3 agents running (`claude-api`, `codex-ui`, `cursor-tests`), events collide.
- **State Model per Agent Session:**
  - `running` (actively executing tools / generating)
  - `waiting_approval` (blocked on user decision — highest priority)
  - `waiting_input` (asked a clarifying question)
  - `completed` (finished turn/task)
  - `errored` (non-zero exit, test failure, crash)
  - `idle` (session open, nothing running)
- **Smart Approval Queue:**
  - Approvals enter a **FIFO queue with priority boost** (if an agent has been blocked > 60s, it bubbles up).
  - **Only ONE approval is "Active on Earbuds" at a time.** You never accidentally pinch-approve Agent B while hearing Agent A's prompt.
  - Each spoken prompt binds to a unique `approval_id` and starts a **15-second Pinch Window**. When resolved (or timed out), the next queued approval advances after a 1-second breath.
- **Anti-Spam Batching:**
  - Informational `completed` events coalesce over a **4-second debounce window**: instead of 3 separate TTS announcements, you hear *"3 agents finished: api, web, and tests."*

### 3.2 Four-Tier Risk Classification (Hard Safety Engine)
Every incoming tool/command approval is parsed locally (zero LLM call, <1ms deterministic rules + regex AST inspection):

| Risk Tier | Examples | Earbud Pinch Allowed? | Voice Approve Allowed? | UX Behavior |
| :--- | :--- | :--- | :--- | :--- |
| **Tier 1: Safe** | Read-only commands (`ls`, `git status`, `git diff`, `rg`), unit tests (`npm test`, `pytest`, `swift test`), linters, formatters | **Yes** | **Yes** | Right-ear chime → brief TTS → 15s pinch window |
| **Tier 2: Standard** | Writing/editing project source files, installing dev packages (`npm install`), `git add`, `git commit`, local builds | **Optional** *(user toggle, off by default for new users)* | **Yes** *(with confirmation)* | Right-ear chime → brief TTS naming file/action → Notch card expands |
| **Tier 3: Elevated** | Modifying `.env`/config/CI files, `git push`, Docker commands, network calls (`curl` POST), package publish | **NEVER** | **NEVER** | Center low pulse → TTS *"Elevated action in `repo`—review on screen"* → Notch expands (or Phone push if AFK) |
| **Tier 4: Critical** | `rm -rf`, `sudo`, `git push --force`, `git reset --hard`, SQL `DROP`/`DELETE`, shell pipes (`curl \| sh`), modifying `~/.ssh` or outside workspace | **NEVER** | **NEVER** | Distinct warning tone → TTS *"Critical command blocked—screen review required"* → Red Notch alert with full diff/command |

- **Per-Repo Auto-Approve Rules (Optional):** Users can whitelist recurring safe commands per project (e.g., auto-approve `swift test` in `nothing-pilot` with a subtle left-ear tick).

### 3.3 Agent Integration Adapters
All adapters talk to one local daemon endpoint (`~/Library/Application Support/NothingPilot/agent.sock` Unix socket + `http://127.0.0.1:47321` localhost fallback):

1. **Claude Code (First-Class, Phase 1):**
   - One-click installer writes hooks into `~/.claude/settings.json`:
     - `PreToolUse` → sends tool name, args, cwd, session ID → **blocks until Nothing Pilot returns `allow` / `deny` / `ask`** (with optional steering reason!).
     - `Notification` → forwards idle/input-needed alerts.
     - `Stop` → marks session `completed` and triggers summary earcon/TTS.
2. **Codex CLI / OpenAI Agents (Phase 1–2):**
   - Wrapper / notification hook + MCP approval bridge.
3. **MCP Server (`nothing-pilot-mcp`, Phase 1):**
   - Exposes `announce_status`, `request_human_approval`, and `ask_user_voice` tools so **Cursor, Antigravity, Windsurf, or custom agents** can plug in immediately.
4. **Generic CLI (`np-notify`, Phase 1):**
   - `np-notify done "Build finished"` or `np-notify approve "Run migrations?"` — lets any shell script, `make` target, or CI watcher use the exact same Notch + Earbud pipeline.

### 3.4 Timeout, Cancellation & Session Laps
- **Pinch Window Timeout (15s):** Does *not* auto-deny the agent! It simply releases your earbud media controls back to Spotify/music and leaves the approval waiting safely in the Notch (and Phone if AFK).
- **Session Laps (Aria-inspired):** Tracks active agent time, blocked-on-human time, approval count, and completed tasks per session—viewable in a minimal daily summary inside the Notch.

---

## 4. Mac Experience (UI & UX Deep Dive)

### 4.1 The MacBook Notch Cockpit
Lives seamlessly around the MacBook hardware notch (with a sleek floating pill fallback on external monitors or non-notch Macs).

- **State 1: Dormant Pill (Notch-flush, 0 visual clutter)**
  - Left wing of notch: Active agent dot-matrix pulse (e.g., `● 2` in crisp white; pulses Nothing Red when approval is pending).
  - Right wing of notch: Connected Nothing/CMF bud glyph + lowest bud battery % (e.g., `84%`) + tiny ANC icon.
- **State 2: Glance Toast (Auto-expands 18px below notch for 3s)**
  - On agent completion, battery <15%, or earbuds connecting (AirPods-style sleek Nothing card showing exact SVG/render of your Nothing/CMF model + L / R / Case battery rings).
- **State 3: Expanded Cockpit (Hover, Click, Global Hotkey, or High-Risk Approval)**
  - Smooth spring animation expanding directly out of the notch (~420×300pt), black glass matte aesthetic with subtle dot-matrix dividers.
  - **Top Segmented Switcher:** `[ AGENTS (2) ]` | `[ NOTHING X ]` | `[ AUDIO / AFK ]`
  - **Tab 1 — Agents:**
    - **Pending Approval Card (pinned at top when active):** Repo name, agent badge (`Claude`, `Codex`, `MCP`), Risk Tier pill (`SAFE` green / `ELEVATED` amber / `CRITICAL` red), humanized summary + expandable raw command/diff preview, `Approve (⌘⏎)`, `Deny (⌘⌫)`, and quick inline `Steer…` text input.
    - **Active Sessions List:** Live status, elapsed time, last tool run, click to focus that terminal/IDE window.
    - **Quick Mode Strip:** `Silent` / `Earcons Only` / `Full TTS + Pinch`.
  - **Tab 2 — Nothing X (Full Hardware Control):**
    - Connected device header with L / R / Case battery bars + charging bolts + In-Ear status dots.
    - **Noise Control Slider/Segmented Pill:** `ANC (Low/Mid/High/Adaptive)` • `Transparency` • `Off`.
    - **EQ & Bass:** Preset pills + interactive 3-band EQ + Ultra Bass / Bass Enhance level slider (auto-hidden if model doesn't support it).
    - **Quick Toggles:** Low Latency, In-Ear Detection, Dual Connection, Find My Buds (L/R), **Mic-Lock** (keeps Mac's built-in/external mic active so calls/STT never drop your buds into terrible HFP 16kHz audio!).
  - **Tab 3 — Audio & AFK:**
    - Earcon & ANC-Tap toggles, TTS Engine selector (`macOS Neural` vs. `Kokoro Local 82M`), Voice picker + Test button, **Pair Mobile (QR)** status, and App-Aware Automation rules.

### 4.2 Desktop-Native Superpowers (Beyond Nothing X Mobile)
1. **Mic-Lock (Anti-HFP Guard):** Monitors `CoreAudio` default input device. When Nothing/CMF earbuds connect, automatically locks input to your MacBook/USB mic so your earbuds stay in crisp A2DP stereo even during Zoom/Slack calls or Voice Steering.
2. **App-Aware Auto-Switching:**
   - Zoom / Google Meet / Slack Huddle active → auto-switch to **Transparency** (and mute agent TTS!).
   - Fullscreen game / Steam / GeForce NOW → auto-enable **Low Latency Mode**.
   - Spotify / Apple Music vs. YouTube / Podcasts → optional per-app **EQ preset** switching.
3. **Global Keyboard Shortcuts:**
   - `⌥⇧A`: Cycle ANC / Transparency / Off
   - `⌥⇧Space`: Expand/Collapse Notch Cockpit
   - `⌥⇧Y` / `⌥⇧N`: Approve / Deny active pending agent request from *any* app without switching windows
   - `⌥⇧V`: Push-to-Talk Voice Steering

### 4.3 Local, Free TTS & Audio Ducking Pipeline
- **Tier 1 (Built-in, 0 MB):** `AVSpeechSynthesizer` with automatic selection of the best installed macOS Enhanced/Premium voice.
- **Tier 2 (Optional Local Neural, ~80 MB):** **Kokoro-82M** (Apache 2.0) running locally via `sherpa-onnx` Swift / MLX, downloaded on-demand in Settings.
- **Command Humanizer:** Deterministic local text normalizer converts ugly CLI syntax into crisp 3–5 second spoken briefs (`pytest tests/auth_test.py -v` → *"Claude wants to run auth tests"*).
- **Audio Ducking:** Temporarily lowers active media playback (Spotify/Apple Music via AppleEvents or system volume ramp) to 25% during speech, plays stereo earcon + TTS through `AVAudioEngine`, then smoothly fades music back to 100%.

---

## 5. Earbuds Experience (UI & UX Deep Dive)

Everything the user experiences *with their eyes closed or away from the screen*:

### 5.1 Layered Signaling Ladder
| Event | Visual (Notch) | A1: Spatial Earcon | A2: Physical ANC Tap | TTS Speech |
| :--- | :--- | :--- | :--- | :--- |
| **Agent Completed** | Subtle green tick | **Left ear** soft dot-matrix blip | None | Batched digest (if TTS on): *"Claude finished `auth.ts`"* |
| **Safe Approval Needed** | Pulsing amber badge | **Right ear** rising double-chime | Optional 1.5s Transparency pulse | *"Claude in `api` wants to run tests. Double-pinch to approve."* |
| **Elevated / Critical Approval** | Auto-expands Red card | **Center** low warning pulse | Optional 2s Transparency pulse | *"High-risk command in `api`. Check your screen."* |
| **Error / Build Failed** | Red error dot | **Center** short descending tone | None | *"Build failed in `web-app`."* |

### 5.2 Pinch-to-Approve State Machine (Universal Across Nothing & CMF)
Because macOS doesn't expose raw proprietary pinch frames on all models, we use **`MPRemoteCommandCenter`** (macOS Media Remote interception) **strictly during an active 15-second Approval Window**:
1. Approval arrives → App temporarily claims `nextTrack`, `previousTrack`, and `togglePlayPause` remote commands.
2. **Double-pinch (`Next Track`)** → **APPROVE** → plays crisp tactile click + *"Approved"* → immediately releases media controls.
3. **Triple-pinch (`Previous Track`)** → **DENY** → plays soft low click + *"Denied"* → immediately releases media controls.
4. **Single-pinch (`Play/Pause`)** → **READ DETAILS** → speaks the exact raw command and resets the 15s timer.
5. **No input after 15s** → plays soft neutral fade-out tick → releases media controls (music resumes normally) → approval remains pending in Notch/Phone.

> **Edge Case Guard:** If the user is actively on a phone/Zoom call (`CoreAudio` call state or mic active), Pinch-to-Approve and TTS are **automatically suppressed** so you never accidentally approve a command while trying to mute or hang up!

### 5.3 CMF Smart Dial Superpower (Buds Pro 2 / Neckband Pro)
For CMF devices with a physical **Smart Dial** on the case/neckband:
- When approvals are pending, **rotating the dial** cycles through the pending approval queue in the Notch (speaking each repo/action name), and **pressing the dial** approves (safe tier) or opens the diff on screen.

### 5.4 Voice Steering (Phase 2)
- Triggered via earbud Voice Assistant gesture (Pinch & Hold) or `⌥⇧V`.
- Local **Whisper.cpp** / Apple `SFSpeechRecognizer` transcribes locally (free, offline, <300ms):
  - *"Status"* → reads a 1-sentence rollup of all running/done/blocked agents.
  - *"Approve"* / *"Deny"* / *"Approve all safe"*
  - *"Tell Claude [instruction]"* → injects a steering message back into the agent hook/session.

---

## 6. Phone Experience (UI & UX Deep Dive)

Designed for **AFK / Walk-Away Mode** (making coffee, stepping away from your desk, commuting while agents run at home).

### 6.1 Automatic Presence Handoff (Zero Duplicate Alerts)
The Mac app continuously computes a local `PresenceState`:
- **AT DESK:** Mac unlocked + HID idle < 2 min + (earbuds connected to Mac OR user actively typing). → Alerts go to **Mac Notch + Mac Earbuds**. Phone stays silent.
- **AFK / WALK-AWAY:** Mac locked, OR HID idle ≥ 2 min, OR earbuds disconnect from Mac (RSSI drop / Bluetooth link lost). → Alerts seamlessly route to **Mobile Companion**.
- **Manual Override:** One-tap `Force Phone Mode` toggle in the Notch when you know you're about to step away.

### 6.2 Pairing & Zero-Cost Encrypted Transport
- **10-Second QR Pairing (No Accounts / No Login):**
  1. Mac generates a local `X25519` keypair + device ID and displays a QR code in the Notch.
  2. Phone scans QR → establishes shared `AES-256-GCM` session key stored in Keychain/Keystore.
- **Dual Transport:**
  1. **Local Wi-Fi (Primary at home/office):** Bonjour/mDNS discovery + direct encrypted WebSocket (`0ms` cloud hop, \$0, works offline).
  2. **Away from Wi-Fi (Encrypted Relay):** Mac holds an outbound WebSocket to a minimal **Cloudflare Workers + Durable Objects** relay (free tier). Every payload is encrypted on Mac before sending; the relay only sees opaque ciphertext and fires an APNs/FCM silent/alert push to wake the phone.
  3. **Power-User Option:** Direct **Tailscale** IP/MagicDNS URL for 100% self-hosted P2P with zero relay.

### 6.3 Mobile UI & UX Surfaces (iOS First, Android Parity)
- **Live Activity & Dynamic Island (iOS) / Ongoing Notification (Android):**
  - Compact Dynamic Island pill mirrors the Mac Notch: active agent count + pulsing Nothing Red dot when approval is waiting.
  - Expanded Dynamic Island / Lock Screen Live Activity shows the current agent + task + live elapsed timer.
- **Actionable Lock Screen & Apple Watch Notifications:**
  - Safe & Standard approvals have native **`Approve`** and **`Deny`** buttons right on the Lock Screen and Apple Watch (no need to even unlock your phone!).
  - Elevated & Critical approvals require opening the app to inspect the full syntax-highlighted command/diff + slide-to-approve.
- **AFK Earbud TTS via Dual Connection:**
  - Because Nothing/CMF earbuds stay connected to your phone when you walk out of Mac Bluetooth range, the Mobile Companion can optionally speak incoming approval briefs directly into your earbuds using iOS/Android native TTS and let you tap/voice-approve on the go.
- **Minimal Nothing-Styled Mobile App:**
  - Doesn't duplicate the official Nothing X mobile app—stays 100% focused on **Live Agent Sessions, Approval Queue, Diff Viewer, Voice Steering, and Presence Status**.

---

## 7. Three-Phase Implementation Roadmap & Linear Plan

### Phase 1 — macOS Core: Nothing/CMF Controller + Notch Cockpit + Agent Audio/Pinch
*Goal: A working, daily-driver native macOS app with full Nothing/CMF BLE/RFCOMM support, Notch UI, Claude Code hook, Spatial Earcons, free `AVSpeechSynthesizer` TTS, and Pinch-to-Approve.*

- **Epic 1.1: `NothingProtocol` Swift Package**
  - `NP-1`: Device registry & capability matrix for all Nothing + CMF models
  - `NP-2`: `IOBluetooth` RFCOMM/SPP transport + `0x55` packet framer/CRC-16 + contention handling
  - `NP-3`: Battery, ANC/Transparency, EQ/Ultra Bass, Low Latency, In-Ear Detection, Find My Buds commands
  - `NP-4`: Unit tests for packet encoding/decoding & mock hardware simulator (so UI can be developed even without buds connected)
- **Epic 1.2: MacBook Notch Cockpit & Nothing X UI**
  - `NP-5`: Borderless Notch window controller (macOS Notch detection + non-notch floating pill fallback)
  - `NP-6`: Nothing dot-matrix design system + Dormant Pill + AirPods-style Connection HUD
  - `NP-7`: Expanded Cockpit — Nothing X tab (live controls adapted to `DeviceProfile`) + Mic-Lock (`CoreAudio`)
  - `NP-8`: Global keyboard shortcuts + App-aware auto-switching (Zoom/Meet → Transparency)
- **Epic 1.3: AI Agent Engine & Claude Code Bridge**
  - `NP-9`: Local Unix socket / HTTP daemon + Agent session state & priority approval queue
  - `NP-10`: 4-tier Risk Classifier + Command Humanizer + per-repo whitelist
  - `NP-11`: Claude Code hook installer (`PreToolUse`, `Notification`, `Stop`) + `np-notify` CLI + MCP server
  - `NP-12`: Expanded Cockpit — Agents tab (Approval cards, diff preview, inline Steer input, Session Laps)
- **Epic 1.4: Ambient Audio & Pinch-to-Approve**
  - `NP-13`: Spatial Earcons (A1: stereo-panned Nothing-style synthesized chimes) + ANC Tap (A2) + In-Ear Detection gating
  - `NP-14`: Free Local TTS (`AVSpeechSynthesizer`) + smart batching + media audio ducking
  - `NP-15`: Pinch-to-Approve state machine via `MPRemoteCommandCenter` + call-active safety suppression

### Phase 2 — Local Neural TTS, Voice Steering & Hardware Polish
*Goal: Upgrade audio quality to studio-grade free local TTS, add hands-free voice steering, and support CMF Smart Dial + more agents.*

- **Epic 2.1: Local Neural TTS (Kokoro-82M)**
  - `NP-16`: On-demand model downloader (~80 MB) + `sherpa-onnx` / MLX Kokoro inference engine
  - `NP-17`: Voice library preview & low-latency streaming playback
- **Epic 2.2: Local Voice Steering**
  - `NP-18`: Local Whisper.cpp / Apple Speech push-to-talk + Voice Assistant gesture trigger
  - `NP-19`: Intent parser (`status`, `approve`, `deny`, `tell <agent> ...`) + agent reply injection
- **Epic 2.3: Extended Hardware & Ecosystem**
  - `NP-20`: CMF Buds Pro 2 / Neckband Pro Smart Dial approval scrolling
  - `NP-21`: Codex CLI & Cursor native adapters + Protocol Inspector for community-contributed future models

### Phase 3 — Mobile Companion & AFK Presence Handoff
*Goal: Walk away from your Mac and seamlessly approve/steer agents from your phone, Lock Screen, Watch, and earbuds.*

- **Epic 3.1: Presence & E2EE Pairing**
  - `NP-22`: Mac Presence Detector (lock/idle/RSSI/disconnect → automatic Mac↔Phone handoff)
  - `NP-23`: QR Pairing (`X25519` / `AES-256-GCM`) + Bonjour/mDNS local Wi-Fi WebSocket
  - `NP-24`: Zero-knowledge Cloudflare Workers + Durable Objects relay + Tailscale direct option
- **Epic 3.2: Mobile Companion App (iOS First → Android)**
  - `NP-25`: iOS SwiftUI app (Session list, Approval cards, Diff viewer, Slide-to-approve for high risk)
  - `NP-26`: iOS Dynamic Island & Lock Screen Live Activity (`ActivityKit`) + Actionable Push / Apple Watch Approve/Deny
  - `NP-27`: AFK Earbud TTS + Voice Steering over phone Bluetooth
  - `NP-28`: Android companion parity (Ongoing notification, Quick Actions, Material/Nothing monochrome UI)
