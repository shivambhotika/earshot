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

### D-010: Nothing Design System v3.0 Redesign & Full Phase 1–3 Build (2026-12-05)
- **Design Skill Installed:** Added `dominikmartn/nothing-design-skill` v3.0 under `.agents/skills/nothing-design/`.
- **Design System Applied to Mac & Phone:** Strict OLED Dark (`#000000`) & Printed Technical Manual Light (`#F5F5F5`) dual-mode palettes, flat 1px borders, zero shadows/blur/gradients/spring, subtle ease-out (`200ms`), dot-matrix canvas motif, Three-Layer asymmetric hierarchy (oversized display numbers floating on canvas + compact metadata + ALL CAPS mono labels), mechanical Segmented Progress Bars, and Nothing Red (`#D71921`) strictly reserved for urgent signals.
- **Full Stack Completed:**
  - `macos/AgentBridge`: Local HTTP/JSON server (`:47321`), 4-tier Risk Classifier, Command Humanizer, Presence Detector, QR E2EE (`AES-256-GCM`), and LAN Mobile PWA asset server (`/mobile`).
  - `macos/AudioEngine`: A1 Spatial Earcons (pure `AVAudioEngine` stereo chimes), free local `AVSpeechSynthesizer` TTS + 4s batching, `MPRemoteCommandCenter` Pinch-to-Approve controller, and Phase 2 local Voice Intent Parser.
  - `tools/`: Claude Code hook (`claude-hook.sh`), `~/.claude/settings.json` installer (`install-claude-hooks.sh`), and `np-notify` CLI.
  - `relay/`: Zero-knowledge Cloudflare Workers + Durable Objects E2EE relay (`worker.js`, `wrangler.toml`).
  - `mobile/`: Nothing Design System v3.0 Mobile AFK Companion PWA (works on iOS Safari & Android Chrome with Doto/Space Grotesk/Space Mono, Dark/Light mode, Approve/Deny/Steer, and AFK phone TTS into Dual-Connected earbuds) + iOS `ActivityKit` Dynamic Island blueprint (`PilotLiveActivity.swift`).
  - `macos/NothingPilotApp`: Full redesign integrating `NothingProtocol` + `AgentBridge` + `AudioEngine`, native QR code generator, and signed `Nothing Pilot.app`.

### D-011: Hardware Notch Geometry Fix, Contextual CMF Tap vs. Nothing Pinch UX, and Live On-Device STT (2026-12-05)
- **Notch Fit Fix:** Added `NotchGeometry` reading `NSScreen.safeAreaInsets.top` and `auxiliaryTopLeftArea`/`auxiliaryTopRightArea`. Dormant Pill now wraps cleanly around left & right wings of the physical camera cutout (`cutoutWidth + 164pt`), and Expanded Cockpit reserves `notchHeight + 8pt` top clearance so tabs never hide behind the camera.
- **Contextual Device Controls:** Added `HardwareControlStyle` (`.tap` for CMF Buds/2/2a/Pro, `.tapAndDial` for CMF Buds Pro 2/Neckband Pro, `.pinch` for Nothing Ear lineup, `.button` for Headphones). Both UI badges and spoken TTS prompts adapt automatically (`Double-tap` vs. `Double-pinch` vs. `Double-press`).
- **Live On-Device STT:** Wired Apple's built-in `SFSpeechRecognizer` (`requiresOnDeviceRecognition = true`, 0 MB download, 100% free & offline) via `LiveVoiceListener`, accessible via `LISTEN (⌥⇧V)` in the Notch or Menu Bar. Added `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` to `Info.plist`.

### D-012: Local Model Orchestration (Kokoro-82M + Whisper/Parakeet), QR in Nothing X Tab, and Universal Multi-Agent Harness (2026-12-05)
- **Model Orchestrator:** Added `ModelOrchestrator.swift` to auto-discover existing STT/TTS weights across standard Mac caches (`~/Library/Application Support/NothingPilot/models`, `~/.cache/huggingface/hub`, `~/.cache/whisper`, `~/.cache/mlx_audio`, `superwhisper`, `/opt/homebrew/share/whisper-cpp`) so users never duplicate downloads.
- **Compact Local Models (`tools/download-models.sh`):** Disk-safe downloader with 700 MB safety buffer. Downloads **Kokoro-82M int8** (~88 MB, 4.45 UTMOS, Apache 2.0) + voices (~27 MB) + **Whisper `base.en` q5_1** (~57 MB, MIT) = ~172 MB total (leaving >1.2 GB free on the user's M4 Mac).
- **QR in Nothing X Tab:** Moved `phonePairingCard` directly into the `NOTHING X` hardware tab so all device + phone pairing controls live together.
- **Universal Multi-Agent Architecture:** Built zero-dependency stdio MCP server (`tools/nothing-pilot-mcp.py`), universal auto-detector/installer (`tools/pilot-setup.sh` supporting Claude Code, Codex, Gemini/Antigravity, Cursor), and cloud webhook endpoint (`POST /webhook/:source/:deviceID` in `relay/worker.js` for Devin & CI agents).

### D-013: True Around-the-Notch Bezel Layout, Fluid Animation, Crisp Naming & Live Media Bar (2026-12-05)
- **True Around-the-Notch Geometry:** Added `NotchBezelShape` with concave top ears curving seamlessly from the screen bezel. Expanded top bar (`560pt` wide) sits directly **ON the physical camera notch row** (Left = `PILOT | BUDS | VOICE` tabs, Center = physical camera cutout, Right = monoline icons for `mic`, `sun.max`/`moon`, `chevron.up`), eliminating all wasted space below the notch.
- **Fluid Motion + Click-Outside Collapse:** Single-canvas SwiftUI cubic-bezier animation (`0.22, 1.0, 0.36, 1.0`, `240ms`) + global outside-click monitor so clicking anywhere on the desktop collapses the Notch smoothly.
- **Live Media Player + Per-App Volume (`MediaControlManager.swift`):** Polls Spotify & Apple Music natively for track, artist, album artwork thumbnail (shown in both Dormant Pill left wing and persistent Expanded Now Playing bar), Prev/Play-Pause/Next controls, and **app-specific media volume + mute toggle** (adjusting only Spotify/Music without touching system or TTS volume).

### D-014: Real Kokoro-82M Inference, AVRCP NowPlaying Tap Fix, Call-Active Guard, Browser YouTube Media & Pitch-Black Notch Blend (2026-12-05)
- **Real Kokoro-82M Voice (`tools/kokoro-speak.py` + `LocalTTSEngine`):** Selecting `Kokoro-82M (int8)` in the Notch now genuinely runs `kokoro-v1.0.int8.onnx` + `voices-v1.0.bin` via `uv run --with kokoro-onnx --with soundfile` + `afplay`, with instant fallback to Apple Neural.
- **AVRCP Earbud Tap Fix (`PinchApprovalController`):** Now claims `MPNowPlayingInfoCenter` + runs a silent `AVAudioEngine` keep-alive buffer strictly during the 15s approval window so macOS delivers CMF Buds Double-Tap (`Next Track`) & Triple-Tap (`Previous Track`) to Nothing Pilot instead of Spotify/Chrome, then immediately releases control.
- **Call-Active Safety Guard (`CallDetector.swift`):** Detects active macOS microphone capture (`kAudioDevicePropertyDeviceIsRunningSomewhere`) so Zoom/Meet/FaceTime/Slack/Phone calls are NEVER interrupted by Earcons, ANC Tap, TTS, or Tap-to-Approve.
- **Browser Media + Per-Tab Volume (`MediaControlManager.swift`):** Added Google Chrome, Arc, Brave, and Safari support for YouTube/Twitch/SoundCloud tabs—auto-extracts YouTube thumbnails (`i.ytimg.com`), controls Play/Pause/Next, and adjusts per-tab `video.volume` + mute.
- **Pitch-Black Hardware Blend + Aria Auto-Expand:** True `Color.black` canvas with zero dormant border in Dark Mode (forged into the hardware notch), sleeker `580×376` proportions, and smooth auto-expand on Critical/Elevated approvals.

### D-015: Customizable Earbud Tap Mapping + Calibration, Unmistakable Mechanical Switches, and Auto-Stopping Voice STT (2026-12-05)
- **Earbud Gesture Mapping & Live Calibration:** Added `EarbudGestureMapping` (`NEXT TRACK`, `PREV TRACK`, `PLAY / PAUSE` → `APPROVE` / `DENY` / `READ DETAILS` / `OFF`) and a live **`TEST BUDS TAP`** 12s calibration mode in the `VOICE` tab so users immediately see which Bluetooth AVRCP signal their Left vs. Right bud sends and can remap it in 1 click.
- **Unmistakable UI On/Off States:** Replaced native white macOS `Toggle`s with custom `nothingSwitch` (explicit `ON` + Red track + white knob right vs. `OFF` + dark track + gray knob left), and upgraded `modeSegment` to use a crisp leading red indicator dot + high-contrast border instead of glaring pure-white blocks.
- **Voice Listening Auto-Stop Fix:** Fixed `LiveVoiceListener` getting stuck in `[LISTENING...]` by adding 1.6s end-of-speech silence auto-stop, hard 6s timeout, and a guaranteed `onStopped` cleanup callback on every exit path.

### D-016: Real LAN IPv4 QR Fix, Bundled Mobile Assets, Sweet-Spot Configurable Timings & Human Gesture Copy (2026-12-05)
- **QR Scanning Fix:** Added `NetworkAddressHelper.localWiFiIPv4()` (`getifaddrs` preferring `en0`) so the QR code encodes the Mac's real Wi-Fi IP (`http://192.168.x.x:47321/mobile`) instead of `.local` (which Android cameras fail to resolve). Also bundled `mobile/` directly inside `Nothing Pilot.app/Contents/Resources/mobile/` via `build-app.sh`.
- **Sweet-Spot Configurable Timings:** Updated defaults from rushed (`15s` / `1.6s` / `12s`) to ergonomic sweet spots (`30s` approval window selectable `15s/30s/60s`; `2.5s` voice end-of-speech pause selectable `2.0s/2.5s/3.5s` with `12s` max; `30s` tap calibration).
- **Human Gesture Naming:** Replaced technical AVRCP labels (`NEXT TRACK`, `PREV TRACK`) with native human language (`SKIP FORWARD`, `SKIP BACK`, `PLAY / PAUSE`) + `TRY A TAP (30s)`.
- **Native Mobile Tooling Verified:** Confirmed both Xcode 26.6 (`xcodebuild`) and Android SDK (`java`, `gradle`, `adb`, `~/Library/Android/sdk`) are installed on this Mac for building the native iOS app and distributable Android APK next.

### D-017: System-Wide Bug Fixes, Mac Delight Touches, Native iOS App & Compiled Signed Android APK (2026-12-05)
- **Critical Bug Fixed:** `mobile/index.html` used relative `styles.css` / `app.js` which 404'd when opened at `/mobile` without trailing slash. Fixed to `/mobile/styles.css`, `/mobile/app.js`, `/mobile/manifest.json` and verified all 3 return `200 OK` over LAN (`192.168.0.8:47321`).
- **Mac Notch Delight Pass:** Added Aria-style 1-tap **`ALWAYS`** allow (per-repo safe/standard whitelist in `AgentBridgeServer`, never bypassing Elevated/Critical), AirPods-style 3.2s **`CONNECTED`** glide banner on earbud link, and **Hover-to-Peek** active track title on the dormant pill.
- **Native Android APK (`mobile/android/`):** Built native `MainActivity.java` (OLED `#000000`, `nothingpilot://pair` deep link, native Android `TextToSpeech` JS bridge into Dual-Connected CMF Buds) + `build-apk.sh` compiling and signing a verified **`mobile/android/dist/NothingPilot.apk`** with Android SDK 35.
- **Native iOS App (`mobile/ios/`):** Built `NothingPilotMobileApp.swift` (SwiftUI iOS 17+ Nothing Design v3.0, live polling, Approve/Deny, `AVSpeechSynthesizer` AFK earbud TTS, Dark/Light mode) alongside `PilotLiveActivity.swift`.

### D-018: Auto-Hide Notch, Icon-First Pill, Micro Battery Bar, and YOLO / Autonomous Guard Mode (2026-12-05)
- **Auto-Hide Notch (`autoHideNotch = true`):** Dormant pill hides flush inside the physical MacBook hardware notch until mouse hover, incoming approval, bud connect, or `⌥⇧Space`. Toggleable in `BUDS`.
- **Icon-First Dormant Pill:** Removed redundant `PILOT` text. Left wing shows clean monoline icon (`earbuds` + status dot, album art when playing, or red count on pending approval); right wing shows monoline ANC icon + 4-segment micro battery bar + `%`.
- **YOLO / Autonomous Guard (`GuardMode`):** Added 3 modes in `PILOT` (`GUARD ALL` • `YOLO GUARD` • `MONITOR`) so power users running `--dangerously-skip-permissions` / full-auto agents let Safe/Standard actions fly uninterrupted while keeping a hard circuit-breaker on Critical/Elevated commands (or pure ambient narration in `MONITOR`).

### D-019: Signed Android APK Compiled, Top-Bar QR Icon, Multi-Tab YouTube Detection & Ruthless UI Simplification (2026-12-05)
- **Android APK Compiled:** Installed `openjdk@17` and compiled + verified signed `mobile/android/dist/NothingPilot.apk` (Android SDK 35).
- **Top-Bar QR Icon:** Moved Phone Companion QR to a `qrcode` monoline icon right alongside `mic`, `sun.max`/`moon`, and `chevron.up` in the top-right notch row.
- **Multi-Tab Browser YouTube Detection:** Upgraded `MediaControlManager` to scan **all tabs across all windows** of Google Chrome, Brave, Arc, and Safari (plus added `NSAppleEventsUsageDescription` to `Info.plist`) so background YouTube tabs show up with thumbnail + per-tab volume.
- **UI Subtraction:** Removed confusing dev-only `CMF BUDS SIMULATOR` toggle, replaced cryptic 3-button signaling mode with plain **`SPOKEN VOICE ALERTS`** + **`SPATIAL EARCONS`** switches, and simplified 3-way Guard bar into a single **`APPROVAL GATES`** toggle (`ON` = catch approvals for Devin/Cursor/Claude/Codex; `OFF` = pure Monitor & Voice Announcements only).

### D-020: Emergency Anti-Spam & Earbuds-Only Speaker Guard + 1-Click Mute (2026-12-05)
- **Monitor-First Default:** Changed default `guardMode` to `.monitorOnly` (`APPROVAL GATES = OFF`) and filtered read-only tools (`Read`, `Glob`, `Grep`, `LS`, `TodoWrite`, `WebSearch`, `WebFetch`) directly inside `tools/claude-hook.sh` so `--dangerously-skip-permissions` Claude Code sessions NEVER flood approvals or ramble through tool calls.
- **Earbuds-Only Audio Guard (`onlySpeakInEarbuds = true`):** Nothing Pilot now strictly checks `deviceState.isConnected` before playing TTS/Earcons and immediately calls `tts.stop()` when earbuds go back into the case—zero audio ever leaks out of MacBook speakers!
- **Instant 1-Click Mute:** Added a top-right Notch `speaker.wave.2`/`speaker.slash` mute icon AND a `Mute / Unmute All Voice` Menu Bar action that immediately kills any in-progress TTS.

### D-021: Comprehensive Security, Risk Classifier, Audio, Bluetooth & Mobile Hardening (2026-12-05)
- **Safety / Passthrough:** Monitor & YOLO non-gated modes now return `.passthrough` (NEVER synthetic `.allow`); `claude-hook.sh` prints nothing on `.passthrough` so Claude's own permissions remain intact. Steering notes now always send `deny` + reason so Claude Code reads them.
- **Auth & Zero Wildcard CORS:** Removed `Access-Control-Allow-Origin: *`. Agent endpoints (`/v1/approvals`, `/v1/events`) require loopback + persistent `0600` token (`~/Library/Application Support/NothingPilot/agent-token`). Phone endpoints require persistent pairing key (`pairing.json`). Relay `/webhook` requires `X-Webhook-Token` + 24+ char room ID.
- **Hook Safety & Expiry:** `AgentBridgeServer` expires pending approvals when waiting connections close; `claude-hook.sh` uses 55s timeout; `install-claude-hooks.sh` creates timestamped backups, aborts on invalid JSON, targets `Bash|Edit|Write` with 60s timeout, and supports `--uninstall`.
- **Risk Classifier Hardened:** Blocked pipes, redirects, `$(...)`, backticks, newlines, `find -delete/-exec`, `xargs`, `git clean -fdx`, `git push +main`, and `rm --recursive` (all covered by unit tests).
- **Audio & Bluetooth:** Non-blocking instantly interruptible Kokoro TTS, `isBluetoothAudioOutputActive()` via CoreAudio instead of RFCOMM, high-risk Notch auto-expand preserved during calls, unified voice/tap target ID, background `btQueue` RFCOMM with `2s → 5s → 15s` backoff, Nothing/CMF-scoped Mic-Lock, `UserDefaults` persistence, screen-change repositioning, screen-lock & click presence detection, zero hardcoded user paths.
- **Mobile & Open Source:** Pairing key auth in `mobile/app.js`, diffed DOM rendering (preserves steer drafts), 1.5s hold-to-confirm on high-risk actions, no double-TTS when `AT DESK`, plus `README.md` and `LICENSE` (MIT).

### D-022: Full Fix-Everything Pass — Repo Hygiene, Safety, Phone HMAC + Android Watcher, Media Queue, Earbud Controls, Plain-English Copy & iOS XcodeGen Project (2026-12-05)
- **Repo Hygiene:** Untracked `mobile/android/build/` and `tools/__pycache__/`, removed draft `icons/` (keeping `brand/`), documented `python3 brand/make-icons.py` in `README.md`.
- **Safety & Approvals:** Expanded `PreToolUse` matcher to `Bash|Edit|MultiEdit|Write|NotebookEdit` with `repoPath` keying; added music-playing tap guard + 1.5s double-confirm + 3s undo in `PinchApprovalController`; sequential `shortNumber` IDs; earbuds-only audio checks CoreAudio BT output only; narrowed `CallDetector` so dictation tools (Wispr Flow) don't mute alerts; added `BridgeSecurity` (16 KB header / 256 KB body caps, constant-time compare, IPv6 loopback handling, 10-fail/60s rate limit).
- **Phone Companion:** Switched phone auth to per-request HMAC-SHA256 (`X-Pilot-Sig` + `X-Pilot-Ts`, ±30s skew + replay cache) across `AgentBridge`, `mobile/app.js` (pure-JS SHA-256 for plain-HTTP LAN), Android, and iOS; added Android `PilotWatcherService` foreground service + notification Approve/Deny actions; polished phone copy, `<textarea>` steer, and install card snooze/platform detection.
  - **Future APNs / FCM Push Sketch (via `relay/`):** When moving beyond LAN polling to true background push on iOS/Android, the phone registers its APNs/FCM device token with `POST /push/register` on `relay/` (authenticated with the pairing-derived HMAC key). When the Mac is `AWAY` and an approval arrives, `AgentBridgeServer` POSTs an encrypted payload (approval ID, short summary, risk tier) to `relay/push/send`, which fans out a high-priority APNs/FCM push so the phone wakes even when killed or locked.
- **Media Player:** Moved all `NSAppleScript` execution off `@MainActor` onto a dedicated serial background queue; adaptive 2.5s/10s polling; 60s per-browser error backoff; real `video/audio.paused` detection with "Allow JavaScript from Apple Events" hint + Help; testable `pickNowPlaying` priority picker; targeted Safari/Chromium `(windowIndex, tabIndex)`; 150ms debounced volume; `NSCache` album art; smart previous-track (`currentTime > 3` seek vs `.ytp-prev-button`).
- **Earbud Controls & Copy:** Added 30s auto-reset + disconnect reset + in-ear confirmation + `RING BOTH`; optimistic toggle updates with 2s hardware confirmation revert (`[DIDN'T STICK — RETRY]`); 3-way `SILENT / SOUNDS / VOICE` alert control; full `UserDefaults` persistence for all user settings; greyed-out disconnected controls; plain-English Mac UI labels, sentence-case menu bar with real key equivalents, concise `Info.plist`, and `Stop` hook transcript summary.
- **iOS Project:** Added `mobile/ios/project.yml` (XcodeGen) + `Info.plist` (`nothingpilot://` scheme, local network usage), generated `NothingPilotMobile.xcodeproj`, and verified clean `iPhone 17` simulator build.

### D-023: Standalone Pairing View, One-QR Android/iPhone Flow & Mac/Phone UI Polish (2026-12-05)
- **Mac Standalone Pairing View:** Replaced `showQRDrawer` with `CockpitScreen.pairing` (184pt 4x Retina QR with `M` error correction + 12pt white quiet zone, exact 3-step copy, `[WAITING FOR PHONE]` → `[PHONE CONNECTED ✓]` / `[ANDROID APP CONNECTED ✓]` auto-close, `NO WI-FI` / `CAN'T START` edge states, inline `NEW CODE` rotation, `Pair phone…` menu bar item, `Esc` dismiss, and first-launch nudge).
- **One-QR Phone Landing & Versioned APK:** Added full-screen `#welcome` (Android APK download + Chrome `intent://` handoff with `pilot_host`/`pilot_port`/`pilot_key` extras, iPhone Safari vs non-Safari Add to Home Screen keeping `#key=`, Desktop fallback) and full-screen `#pairCard` (with `401` unpaired copy); versioned `NothingPilot-1.0.1.apk` + `latest.json` + daily in-app update banner + `NP_KEYSTORE`/`NP_KEYSTORE_PASS` release signing.
- **Phone & Mac UI Polish:** Self-hosted OFL woff2 fonts in `mobile/fonts/` (allowlisted as `font/woff2`), approval card hierarchy (`SHOW COMMAND ▾`, 48px buttons, collapsible `STEER`), sticky bottom thumb bar, `ALL CLEAR` hero, 2-failure offline banner + relative sync time, `AUTO/DARK/LIGHT` theme, `aria-live`, haptics, app badge; Mac top bar reduced to 4 icons, pinned oldest approval across all tabs with keyboard shortcuts (`⏎`/`⌫`/`S`/`Esc`), empty-state CTAs (`SET UP CLAUDE CODE`, `OPEN BLUETOOTH SETTINGS`), `accessibilityReduceMotion`, `.accessibilityLabel`, and uniform 8pt card corners.

### D-024: Public Website (`site/`), One-Line Installer, Release Pipeline & Vercel Deploy (2026-12-05)
- **Public Website (`site/`):** Built zero-framework, strict-CSP Nothing Design System v3.0 site (`index.html`, `privacy.html`, `404.html`, `assets/site.css`, `assets/site.js`, 82.7 KB excluding fonts/og) with self-hosted OFL woff2 fonts, live 4-state CSS notch demo, visitor-aware CTA, `RiskClassifier.swift`-backed safety table, `DeviceCatalog.swift`-generated 20-model device table (`site/scripts/devices.py`), accessible install tabs, `og.png` generator (`site/scripts/make-og.py`), and `install.sh` (POSIX bash, `plutil`, `shasum`, `ditto`, `xattr`, no `sudo`).
- **Release Pipeline:** Added `scripts/release.sh` (release Mac app + optional `NP_SIGN_IDENTITY` signing + zip + SHA-256 + Android APK + `site/release.json`) and `docs/RELEASING.md`.
- **Vercel Deployment:** Added `site/vercel.json` (`/install` rewrite, `/download` & `/github` redirects, strict CSP, `nosniff`, immutable `/assets/` cache) and deployed preview & production via Vercel CLI.

### D-025: Phase 1 Verification of Round-3 Pairing & UI Fixes (2026-12-05)
- **Verified:** Added `testKeyRotationThenValidRePairFromSameIP` proving key rotation + 12 old-key polls + immediate new-key re-pair from the same IP returns `200` on the first try; verified `CommandHumanizer.shortActivity` never leaks secrets and mobile page has zero horizontal overflow (`scrollWidth === clientWidth`); verified Android first-launch paste-to-pair screen (`MainActivity.java`), `NotchPanel` click-to-focus + 600ms Return guard, and unified `PilotStore.currentApproval`.

### D-026: Phase 2 Quick Wins — Login Item, Snooze, Low-Battery Alert, Copy/Open Repo, Touch ID for Critical, Duration Speech, Daily History & Health Check (2026-12-05)
- **Mac Polish & Safety:** Added `LoginItemManager` (`SMAppService.mainApp` + System Settings deep link), persisted `snoozeUntil` (menu bar + long-press mute + notch banner, mutes audio while keeping approvals visible), `BatteryAlertTracker` (<= 15% alert once, re-arms > 30%, dormant pill red dot), `COPY COMMAND` + `OPEN REPO` (`RepoOpener`) on approval cards, `CriticalApprovalGate` (Touch ID / Mac password for Critical approvals with 80-char reason cap, cancel never approves), `DurationFormatter` (natural duration speech >= 60s), `DailyHistoryStore` (`history/YYYY-MM-DD.jsonl` mode `0600`, 14-day retention, humanized summaries only, `TODAY` section + `CLEAR HISTORY`), and `HealthCheckRunner` (12 local checks with `[OK]`/`[FIX]`/`[OFF]` + one-click fixes).

### D-027: Phase 3 — Standalone `pilot` CLI, Bridge CLI/Ask Endpoints, `np-notify` Shim & MCP `ask_user` (2026-12-05)
- **Bridge Endpoints (loopback + `agentToken` only):** Added `/v1/status`, `/v1/buds/state`, `/v1/buds/noise`, `/v1/buds/ring`, `/v1/buds/capture`, `/v1/ask`, `/v1/ask/<id>/wait`, `/v1/ask/<id>/answer`, `/v1/notify`, `/v1/mute`, `/v1/snooze`, and `/v1/approvals/approve-safe`; risky questions matching Critical patterns disable earbud/voice answers (`Answer on screen — this sounds risky.`).
- **`pilot` CLI (`macos/PilotCLI`):** Standalone Swift package (no `IOBluetooth` dependency) bundled at `Nothing Pilot.app/Contents/Resources/bin/pilot`, with `status`, `run` (exact subprocess exit code), `notify`, `ask`, `mute`/`unmute`, `snooze`, `approve-safe`, `buds`, `pair` (Unicode half-block QR), `hooks`, `doctor`, `logs`, `shell-init zsh`, and `install`/`uninstall`. Converted `tools/np-notify` to a thin shim and added `ask_user` to `tools/nothing-pilot-mcp.py`.

### D-028: Phase 4 — Local Calendar Awareness (`EventKit` + `MeetingPolicy`) (2026-12-05)
- **Calendar & Meeting Policy:** Added `NSCalendarsFullAccessUsageDescription` to `Info.plist`, pure `MeetingPolicy` in `AudioEngine` (`.free`, `.inMeeting`, `.preMeetingWarning`, `.postMeetingRecap`, `.betweenMeetings`, `.backToBack` with exhaustive unit tests for all-day, declined, free/busy, overlapping, midnight rollover, and call-without-event), and local in-memory `CalendarMonitor` (`EKEventStore.requestFullAccessToEvents` only when `MEETING AWARE` is toggled on, refreshed on `EKEventStoreChanged` + 5m timer). Exposed in Notch UI & `pilot status`.

### D-029: Phase 5 — Pure Local `PresenceEngine` & Return-to-Desk Recap (2026-12-05)
- **Presence Engine:** Added pure `PresenceEngine` & `PresenceTransitionTracker` in `AgentBridge` evaluating strictly local signals (manual away > screen lock > verified both-buds-not-worn 30s > buds-in-case + 2m idle > configurable `AWAY AFTER` 2/5/10 min idle > at desk), plus return-to-desk recap banner + spoken recap when work completed or approvals arrived while away.

### D-030: Phase 6 — Listen-Only Wear Detection Discovery & Capture Analyzer (2026-12-05)
- **Strict Listen-Only Safety:** Zero new outbound Bluetooth opcodes added. `NothingResponse.wearStatus` is intentionally empty and `DeviceCapabilities.wearStatusVerified` defaults to `false` across all models so `NothingCodec.decodeWearStatus` never runs on unverified frames.
- **Capture & Analysis:** Added `WearCaptureRecorder` (mode `0600`, max 5 MB, 10m auto-stop), pure `WearCaptureAnalyzer` (marker correlation + changing byte detection + confidence score), `DEVELOPER · WEAR CAPTURE` 3-run panel in Notch UI, `POST /v1/buds/capture` bridge hook, `docs/WEAR_STATUS_CAPTURE.md`, and unit tests proving unverified frames never mutate `state.wearing`.

### D-031: Phase 7 — Instant Local `/v1/wait` Long-Poll, Wear OS Per-Tier Notifications & Tailscale Setting (2026-12-05)
- **Bridge Long-Poll:** Added monotonic `revision` on `AgentBridgeSnapshot` and `GET /v1/wait?since=<rev>` (HMAC-signed, holds up to 25s, returns `200` instantly on state change or `204` on timeout, caps 2/IP & 16 total → `429`), verified with real loopback HTTP integration test (`testLongPollWaitEndpointAuthWakeupTimeoutAndCap`).
- **Mobile & Watch:** Switched `mobile/app.js` and Android `PilotWatcherService.java` to `/v1/wait` with `2s → 5s → 15s` network backoff (preserving 401 immediate stop + 429 60s backoff) and Android 15 `onTimeout` handling. Added pure `NotificationPolicy.java` with per-tier channels (`pilot_safe`, `pilot_standard`, `pilot_risky`, `pilot_done`), `setLocalOnly(false)`, and strict Deny+Open-only actions for Elevated/Critical. Added optional `TAILSCALE ADDRESS` setting and documented Tailscale + CMF Watch caveat in `README.md`.

### D-032: Phase 8 — Nothing Phone Glyph Lights (Reflection + Pure Policy + DND/Face-Down Guard) (2026-12-05)
- **Glyph Integration:** Verified Nothing Glyph Developer Kit (`com.nothing.ketchum.GlyphManager`) rules: local debug uses `<meta-data android:name="NothingKey" android:value="test" />` (API key restriction lifted on Android 16+; Android 14–15 requires `adb shell settings put global nt_glyph_interface_debug_enable 1`). Implemented reflection-based `GlyphController.java` (zero proprietary AAR vendored in git; clean no-op on non-Nothing phones) + pure `GlyphPatternPolicy.java` respecting `glyph_enabled`, `glyph_face_down_only` (`Sensor.TYPE_ACCELEROMETER` Z < -7.5), and Android DND (`NotificationManager.getCurrentInterruptionFilter()`). Added `mobile/android/test-logic.sh` running JVM unit assertions for both `NotificationPolicy` and `GlyphPatternPolicy`.

### D-033: v0.2.0 Phase 1 Pre-Flight — Version 0.2.0, Signing Pins, GDK License Audit, Cited Codecs & Mock Coverage (2026-12-05)
- **Versions:** Bumped Mac to `0.2.0` (`CFBundleVersion` 2), `pilot --version` to `0.2.0`, Android to `versionName="0.2.0"` / `versionCode="3"` with pure `UpdateVersionPolicy` (strictly compares `versionCode`, verified `1.0.1` vc=2 → `0.2.0` vc=3 counts as newer).
- **GDK License Audit (Phase 1.1):** Confirmed `Nothing-Developer-Programme/Glyph-Developer-Kit` has `license: null` (no redistribution grant). Kept reflection in `GlyphController.java`, added `com.nothing.ketchum.permission.ENABLE` to `AndroidManifest.xml`, documented optional `mobile/android/libs/glyph-sdk.jar` drop-in in `mobile/android/libs/README.md`, and wired optional `libs/*.jar` into `build-apk.sh`.
- **Signing Continuity (Phases 1.2–1.3):** Verified published 0.1.0 APK cert SHA-256 (`4dde1a14732c3905569673be49b5b44be5578cf5321cc25a5ce3eb8909bc275e`) and pinned it in `scripts/release-pins.txt`; updated `scripts/release.sh` to enforce APK cert pin and require `NP_SIGN_IDENTITY` (allowing `--allow-adhoc` for local tests only). Confirmed 0.1.0 Mac app was ad-hoc signed.
- **Cited Protocol Codecs & Mock (Phases 1.4–1.5):** Added cited `decodeDualList`/`encodeDualListRequest`/`decodeDualDeviceEvent`/`encodeDualConnect` and `decodeGestures`/`encodeGesture` (cited to `yashraut362/nothing-x-mac/web/core/commands.js` & `gesture-profiles.js`), fixed `setCustomEQ` preset-first order + read-back confirmation, added per-model flags (`dualListVerified`, `dualConnectVerified`, `gestureReadVerified`, `gestureWriteVerified` defaulting `false`), `EQShareCodec` (1,000-string fuzz tested), `EQWriteThrottler`, `EQPresetStore`, and extended `MockNothingTransport`. Added `scripts/test-bundle-replace.sh` (Phase 1.6).

### D-034: v0.2.0 Core Engines — Channel Policy, AutoANCPolicy, VoiceNoteStore, Ed25519 AppUpdateVerifier & CLI Parity (2026-12-05)
- **Server-Enforced Channel Policy (Phase 4):** Bound `X-Pilot-Channel` (`app|notification|widget|tile|watch|glyph`) into per-request HMAC in `BridgeSecurity.swift` (maintaining 0.1.0 compatibility when omitted) and enforced `ApprovalChannelPolicy` in `AgentServer.swift` (returns `403 {"error":"needs_screen"}` if any non-`app` channel tries to approve non-Safe or non-current approvals; `tile`/`glyph` never approve/deny). Opened signed phone `POST /v1/snooze` and included `buds` + `snoozeRemainingMinutes` in `AgentBridgeSnapshot`.
- **Auto Noise Control (Phase 3):** Added pure `AutoANCPolicy` in `AudioEngine` (off by default, `meeting > focus > longRun`, user-always-wins override, 30s rate limit, defers during TTS/recording, exact original mode restore).
- **Mac Extras & Native Updater (Phases 5–6.2):** Added `EarconPackStyle` (`PILOT | CLASSIC | OFF`), `VoiceNoteRouter` (never approves/denies even for "approve"/"yes"/"go ahead") + `VoiceNoteStore` (`notes/YYYY-MM-DD.md`, dir `0700`, file `0600`), and `AppUpdateVerifier` (CryptoKit Ed25519 signature, semver with pre-release tags, strict GitHub HTTPS host allowlist, SHA-256 + signer continuity + rollback helper script).
- **CLI Parity:** Added `pilot buds eq [set|preset|export]`, `pilot buds gestures`, `pilot notes [open]`, and `pilot --version` (`0.2.0`).

### D-035: v0.2.0 Mac App UI Wiring — BUDS Native Sections, Auto Noise Control, Voice Extras, Ed25519 Updater & Single-Instance Guard (2026-12-05)
- **Single-Instance Guard:** Added `NSRunningApplication.runningApplications(withBundleIdentifier:)` check in `NothingPilotApp.swift` so launching a second copy never creates duplicate menu bar icons.
- **BUDS Tab (`BudsNativeSections.swift` + `PilotStore+V020.swift`):** Wired capability-gated 3-band Custom EQ (dot track, −6..+6 dB, 300 ms throttled writes, readback `[SAVED]`, hold-to-compare `FLAT` with 10s failsafe, local `eq-presets.json` `0600`, strict `np-eq:1:` share/import preview), Dual Connection toggle with restart confirmation + device list (`THIS MAC` never disconnectable, disconnect confirmation), read-only Gestures table (`gestureWriteVerified == false`), Save/Restore Buds Setup snapshot, and Auto Noise Control (off by default, `MEETING` / `FOCUS` 25/50/90m / `LONG RUN`, user-override chip).
- **VOICE Tab & Capture:** Added `EarconPackStyle` selector, local Voice Notes (`VoiceNoteStore`), native Ed25519 Update Checker (`UPDATE <ver>` notch banner + Homebrew detection + skip version), and `DIAL TURN` / `DIAL PRESS` / `EXPORT .NPCAP` (MAC-redacted) capture tools.

### D-036: v0.2.0 Phase 4 — Android Quick Settings Tile, Home-Screen Widget, Flip-to-Look & `X-Pilot-Channel` Signing (2026-12-05)
- **Channel Signing & Safe-Only Notifications:** Updated `ApprovalActionReceiver.java` to bind `X-Pilot-Channel` (`notification` or `widget`) into per-request HMAC-SHA256 (`method + path + ts + channel + body`) and support signed `POST /v1/snooze`. Tightened `NotificationPolicy.allowsDirectApproveAction` to `safe` ONLY so notification/watch actions match server `ApprovalChannelPolicy`.
- **Quick Settings Tile (`PilotTileService.java`):** Displays live subtitle (`N waiting` / `Clear` / `Snoozed 30m` / `Mac offline` / `Pair with Mac`), uses `unlockAndRun` when locked and API 34+ `PendingIntent` `startActivityAndCollapse`, and NEVER approves or denies.
- **Home-Screen Widget (`PilotWidgetProvider.java`):** 2×2 & 4×2 `RemoteViews` widget showing presence, buds battery, active agents, pending count, stale indicator (`UPDATED Xm AGO` >2m), `OPEN`, `SNOOZE 30M`, and `APPROVE` strictly for Safe approvals with summary visible (hidden in `widget_counts_only` privacy mode).
- **Battery-Safe Flip-to-Look (`GlyphController.java` + `PilotWatcherService.java`):** Registers accelerometer ONLY while `pendingCount > 0` and unregisters immediately on flip-up or resolution; Flip-to-Look re-posts a heads-up notification (never approves, never launches background activity).
- **Build & Tests:** Reordered `build-apk.sh` (`aapt2 link --java` before `javac` for `R.java`), expanded `test-logic.sh` with `WidgetAndChannelPolicy` assertions, and verified `NothingPilot-0.2.0.apk` build.

### D-037: v0.2.0 Phase 6.2 & 6.3 — Ed25519 Release Signing, Schema-2 `release.json`, Changelog & Site Updates (2026-12-05)
- **Ed25519 Signing (`scripts/release-key.sh` + `scripts/release.sh`):** Added zero-dependency CryptoKit Ed25519 keygen/signer writing `~/.config/nothing-pilot/release-ed25519.key` (`0600`) and `macos/NothingPilotApp/Resources/release-pubkey.txt` (bundled by `build-app.sh`). Updated `release.sh` to emit schema-2 `site/release.json` (preserving all v0.1.0 fields + `minMacOS`, `apk`, `notes`, `changelogUrl`) and sign `site/release.json.sig`. Updated `site/vercel.json` with `Cache-Control: no-cache` for `/release.json` and `/release.json.sig`.
- **Website & Changelog (`site/` + `CHANGELOG.md`):** Added `CHANGELOG.md`, `site/scripts/changelog.py` → `site/changelog.html` (`#v0-2-0`, `#v0-1-0`), `/changelog` in `site/sitemap.xml`, `CUSTOM EQ` / `DUAL` / `GESTURES` columns in `site/scripts/devices.py` → `site/assets/devices.json`, hero `NEW IN 0.2 →` chip, returning-visitor banner (`np_seen_version`), `UPDATING` tab with 0.1.0 ad-hoc permission note, two new feature cards, 4 new FAQs, and updated `site/privacy.html`.

### D-038: v0.2.0 Phase 8 — Release Docs & Full Verification Pass (2026-12-05)
- **Docs:** Updated `docs/RELEASING.md` (offline backup instructions for Mac signing cert, pinned Android keystore, and Ed25519 manifest key, plus exact 5-step publish order so live site never points at missing assets) and `README.md` (Updating section + v0.2.0 Safe-only Wear OS note).
- **Full Verification:** Passed `NothingProtocolTests` (12/12), `AgentBridgeTests` (19/19), `AudioEngineTests` (12/12), `PilotCLITests` (4/4), `build-app.sh debug`, `AndroidPolicyTests`, `NothingPilot-0.2.0.apk`, `test-bundle-replace.sh`, `node --check`, and `bash -n`.

### D-039: End-to-End 1-Click macOS OTA, 1-Tap Android OTA & One-Command Publisher (`scripts/publish.sh`) (2026-12-05)
- **macOS 1-Click OTA:** Wired `PilotStore.installAvailableUpdate()` + `INSTALL v<ver> & RELAUNCH` button in `BudsNativeSections.swift`: downloads signed release zip from GitHub allowlist, verifies SHA-256 + `com.nothingpilot.app` bundle ID, executes rollback-safe atomic swap script (`AppUpdateVerifier.installHelperScript`), and relaunches automatically.
- **Android 1-Tap OTA:** Added minimal `ApkFileProvider.java` (serves only `<cacheDir>/ota/update.apk`), `OtaUpdateManager.java` (plain GET `/release.json`, `UpdateVersionPolicy` `versionCode` check, HTTPS GitHub host allowlist + exact SHA-256 verification before launching Android's native package installer), and native OLED `UPDATE v<ver>` banner in `MainActivity.java`.
- **One-Command Publisher (`scripts/publish.sh`):** Single command `./scripts/publish.sh <version>` auto-loads keys from gitignored `.keys/`, packages & signs Mac + Android + `release.json.sig`, creates the GitHub Release, bumps & pushes `shivambhotika/homebrew-tap`, pushes signed `release.json` + `.sig`, and deploys `site/` to Vercel.

### D-040: v0.2.1 — Hotspot & Wi-Fi Switching Continuity + Universal Media & Dual-Device Phone Playback (2026-12-05)
- **Hotspot & Wi-Fi Continuity:** Added `NetworkAddressHelper.pickBestIPv4` (Wi-Fi/Hotspot > USB tether > bridge > Tailscale, rejecting AWDL/link-local), Bonjour `_nothingpilot._tcp.` advertisement on `NWListener`, `NWPathMonitor` instant IP refresh on Mac, and Android `MacDiscoveryHelper.java` (`NsdManager` + `/proc/net/arp` Hotspot peer probe + Tailscale fallback, all HMAC-verified) + `ConnectivityManager.NetworkCallback` auto-reconnect.
- **Universal Media & Dual-Device Phone Media:** Upgraded `MediaControlManager.swift` with VLC/QuickTime/Edge support, multi-tab active-playback selection across 18 web media platforms, automatic macOS HID media-key + system-volume fallback when Apple Events JS is disabled, and signed `POST /v1/phone/media` from Android `PilotWatcherService` (`AudioManager.isMusicActive()`) so Dual Connection phone playback appears in the Mac notch.

### D-041: v0.2.2 — AES-256-GCM E2EE Mesh, Auto-Tailscale Detection, Encrypted Handoff & Dual-Audio Pause (2026-12-05)
- **AES-256-GCM E2EE (`X-Pilot-Enc: 1`):** Added `BridgePayloadCipher` (Swift CryptoKit) and `PilotCrypto.java` (`AES/GCM/NoPadding`) with Encrypt-then-MAC (`X-Pilot-Sig` over Base64 ciphertext) across `/v1/state`, `/v1/wait`, `/v1/approvals/:id/decide`, `/v1/snooze`, `/v1/phone/media`, and `/v1/handoff`, while remaining backwards-compatible with non-`X-Pilot-Enc` v0.2.0/v0.2.1 clients.
- **Auto-Tailscale & Cross-Platform Handoff:** Added `NetworkAddressHelper.tailscaleIPv4()` (`utun*` `100.64.0.0/10`), `fallback_host` persistence in Android `MainActivity`, encrypted `POST/GET /v1/handoff` (8 KB cap, never executes), and automatic Mac media pause when paired Android phone starts playing over Dual Connection.

### D-042: v0.2.3 — Battery Optimizations & Feature Conflict Hardening (2026-12-05)
- **Battery Efficiency:** Paused `MediaControlManager` AppleScript polling while Mac screen is locked (`PresenceDetector.isScreenLocked()`), removed redundant 5s `refreshLANAddress()` from `presenceTimer` (handled by `NWPathMonitor`), and extended Android `PilotWatcherService` offline backoff to 60s with 60s mDNS/ARP discovery throttling (reset immediately on network change).
- **Conflict Guards:** Added 350 ms `suppressPinchUntil` guard in `PilotStore` when `MediaControlManager` posts HID media keys so Notch media clicks never trigger `PinchApprovalController`, and 3.5s `suppressAutoANCUntil` guard during Shoulder Tap pulses so `AutoANCPolicy` never mistakes a Shoulder Tap for a manual user override.

### D-043: v0.2.4 Part 1 — Bridge v2 Crypto & Security Fixes (`S1–S8`, `AGENTS.md`, `HookScopePolicy`, Cross-Language Vectors) (2026-12-05)
- **Non-Intrusive Defaults Rule (`AGENTS.md`):** Recorded mandatory rule that Pilot never changes system-wide or third-party state by default.
- **S1 & S2 (`BridgeCryptoV2.swift` + `AgentServer.swift`):** Added HKDF-SHA256 key separation (`k_sig`, `k_enc`, `k_mac_proof`, `k_push`), newline-separated canonical v2 string covering query/channel/enc/nonce/body-sha256, mandatory AES-GCM replies + `X-Pilot-Proof` on **every** reply including `204 No Content`, 30-day v1 grace window for `< 0.2.4` (`0.2.0–0.2.3`) disabled on `PUBLIC` networks (`426 Upgrade Required`), and cross-language test vectors in `docs/test-vectors/bridge-v2.json`.
- **S3, S4, S6, S7, S8:** Added `web` channel (Safe-only, Elevated/Critical → 403; loopback+Tailscale-HTTPS-only upgrade preventing `X-Forwarded-Proto` LAN spoofing), anonymous Bonjour (`np-<8 hex>`, TXT `v=2`, advertised only when ≥1 device paired and trust != `PUBLIC`), `HandoffGuard` (shell command flagging, 10m expiry, 10/min rate limit, never auto-copies), `shown` SHA-256 digest check (`409 changed`), and `PairedDeviceRegistry` 2-step pending→finalized per-device key migration (`X-Pilot-Device`).
- **Tester #3 & Part 2.3:** Added `HookScopePolicy` (terminal CLI gated by default; T3/Moshi/SDK/unknown apps watch-only; `bypassPermissions` always passthrough; `alwaysAllow` scoped by `entrypoint|repo`) and Tailscale-only away presence in `PresenceEngine`.

### D-044: v0.2.4 Part 1 — Android v2 Crypto, Keystore Wrapping, S1 Proof Discovery, Web S3 & iOS Keychain (2026-12-05)
- **Android v2 (`BridgeCryptoV2.java` + `KeystoreSecretStore.java` + `MacDiscoveryHelper.java` + `PilotWatcherService.java` + `ApprovalActionReceiver.java`):** Implemented RFC 5869 HKDF-SHA256, canonical v2 signing, S1 `X-Pilot-Proof` verification on every response including `204`, irreversible `mac_supports_v2` refusing plaintext replies, AndroidKeyStore AES-GCM secret wrapping, S4 `np-<8 hex>` Bonjour filtering, S5 hotspot-only ARP probing (`activeHotspotSubnetPrefix`), S7 `shown` digest, S8 2-step `deviceMigration` handling, Part 2.1 `endpoints` persistence, and S9 Beta/Stable channel support in `OtaUpdateManager.java`.
- **Web (`mobile/app.js`) & iOS Prototype (`mobile/ios/`):** Plain-HTTP web app sends `X-Pilot-Channel: web` (Safe-only, 403 shows `APPROVE ON YOUR MAC OR ANDROID APP`); iOS prototype moved `np_pairing_key` to Keychain (`SecItem`) and removed hardcoded `192.168.0.8`.
- **Cross-Language Parity & Rogue Server Test:** `mobile/android/test-logic.sh` verifies Java `BridgeCryptoV2` against `docs/test-vectors/bridge-v2.json` and spins up a local rogue `HttpServer` returning HTTP 200 without a proof to confirm S1 rejection.

### D-045: v0.2.4 Tester Feedback Fixes (#1–#6), Mac App Wiring & Part 2.2–2.4 Network Trust / Tailscale MagicDNS (2026-12-05)
- **Phase 0 Non-Intrusive Defaults Migration (`PilotStore.swift`):** `micLockEnabled`, `physicalANCTapEnabled`, and per-turn done sounds now default to **off / long-tasks-only**; existing installs that never explicitly toggled them migrate automatically on first 0.2.4 launch with a one-time dismissible notch notice.
- **Tester Fix #1 (`MicLockPolicy` + `MicLockManager.swift`):** Off by default; 5-second auto-pick window on Nothing/CMF connect; matches connected buds strictly by Bluetooth MAC address (never `"buds"` substring); checks `kAudioDevicePropertyDeviceIsRunningSomewhere` so active calls/recordings are never hijacked; shows 3s `MIC → ... · UNDO` chip.
- **Tester Fix #2 (`PilotClaudeHook.swift` + `tools/claude-hook.sh` + `tools/bench-hook.sh`):** Replaced Python hook with native compiled Swift `pilot hook claude <PreToolUse|Stop|Notification>` reading cached `guard-mode` (`0600`) and tailing last 64 KB backwards of `transcript_path`. Verified 200-run benchmark: `PreToolUse` **p50=3.3ms / p95=4.2ms** (≤25ms budget), `Stop` on 50 MB transcript **p50=14.2ms / p95=15.1ms** (≤40ms budget).
- **Tester Fix #3 (`HookScopePolicy` + `install-claude-hooks.sh` + `NotchCockpitView.swift`):** Only terminal Claude Code CLI sessions are gated by default; T3 Code, Moshi, and SDK apps are watch-only unless opted in via Settings; `bypassPermissions` always passthroughs; `install-claude-hooks.sh` offers `--global` vs `--project` scope with upfront disclosure.
- **Tester Fix #4 (`DoneSoundPolicy`):** Default `LONG TASKS ONLY` (≥60s), 30s coalesce (`N DONE`), per-session mute.
- **Tester Fix #5 (`ShoulderTapPolicy` + `NothingDeviceClient.swift`):** Off by default, Elevated/Critical only, ANC-only, max 1 per 2 min, cancels restore if user switches mode mid-window.
- **Tester Fix #6 (`LocalTTSEngine.swift` + `tools/kokoro-speak.py`):** Offline `kokoro-venv/bin/python` first, multi-path `uv` fallback, persistent `--serve` worker (5m idle exit), errors-only `~/Library/Logs/NothingPilot/kokoro.log`, and `[KOKORO UNAVAILABLE — USING MAC VOICE]` notch chip.
- **Mac App Security & Network Wiring (`PilotStore.swift`, `PilotStore+V020.swift`, `NetworkTrustAndTailscale.swift`, `BudsNativeSections.swift`, `NotchCockpitView.swift`):** Wired S2 legacy v1 warning, S6 explicit handoff card (NEVER auto-writes `NSPasteboard`), S8 paired devices list with `REMOVE`, S9 Stable/Beta update channel toggle, Part 2.1–2.4 `endpoints` provider, Tailscale MagicDNS + `tailscale serve` helper, `sha256(gatewayMAC + subnet)` network trust labels (`HOME`/`WORK`/`PUBLIC`, zero Location permission, unknown defaults `PUBLIC`), and `phoneOnLocalLAN` away signal.

### Design Notes for 0.2.5 / 0.3.0 (Not Built in 0.2.4)
- **Part 2.6 — Two Macs, One Phone:** Store an array of `PairedMacRecord` (`macID`, `displayName`, `deviceID`, `deviceKey`, `endpoints[]`, `lastSeenAt`) in `KeystoreSecretStore` instead of a single `mac_host`. Android `PilotWatcherService` maintains one long-poll connection per paired Mac (or multiplexed foreground watcher with per-Mac backoff), tags notifications/approvals with `[MacName]`, and surfaces a Mac switcher pill at the top of `MainActivity`.
- **Part 3.4 — Bluetooth Between Mac and iPhone Without a Native iOS App:** **Not possible.** iOS Safari and installed PWAs have no Web Bluetooth API and cannot act as a BLE peripheral or RFCOMM peer. Any direct Mac↔iPhone Bluetooth transport requires a native iOS app (CoreBluetooth GATT peripheral/central or MultipeerConnectivity), which is deferred to 0.3.0. For 0.2.5 iPhone without a native app, Tailscale HTTPS (`tailscale serve`) + Web Push + iOS Shortcuts is the sanctioned path.

### D-046: v0.2.4 S9 Beta Channel, Honest Changelog & Site Corrections + Full Verification (2026-12-05)
- **Beta Channel & 24h Gate (`scripts/release.sh`, `scripts/publish.sh`, `site/vercel.json`):** Added `--beta` support writing `/release-beta.json` + `.sig` (never touching `/release.json` or Homebrew tap), `Cache-Control: no-cache` headers for beta manifests, and a 24-hour beta bake gate before stable promotion (overridable only with `--hotfix "<reason>"`).
- **Honest Changelog & Site (`CHANGELOG.md`, `site/changelog.html`, `site/index.html`):** Removed the inaccurate 0.2.2 `"zero plaintext even on untrusted public Wi-Fi"` and 0.2.1 `"verified strictly with your HMAC pairing_key"` claims with explicit corrections, added the full v0.2.4 security + tester-feedback changelog, regenerated `site/changelog.html`, and added the two new FAQs to `site/index.html`.

### D-047: v0.3.0 — Universal Multi-Agent Hooks & Swift MCP, Diff Previews, Session Inbox, iPhone Web Push, Multi-Mac, MediaRemote & Notch UX Overhaul (2026-12-06)
- **Universal Agents & Rich Context (`PilotMCPServer.swift`, `PilotMultiAgentHooks.swift`, `WebPushAndInbox.swift`):** Built native compiled Swift `pilot mcp` (<5ms cold start), deterministic lifecycle hooks + non-destructive backup installers for Claude Code, Cursor, Codex CLI (TOML-order-safe), and Gemini CLI (`pilot hooks install --agent all`), `DiffPreviewBuilder` (`-`/`+` unified previews bound into S7 `shownDigest`), `TerminalOriginDetector` + `SessionWindowFocuser` (`FOCUS <APP>`), and per-session queued steering inbox (`/v1/inbox`, `/v1/inbox/pop`).
- **Interoperability (`WebPushAndInbox.swift`, `mobile/sw.js`, `PairedMacPolicy.java`, `PilotMediaSessionListener.java`, `SessionAndBluetoothHelpers.swift`):** Implemented standards-compliant RFC 8030 VAPID ES256 + RFC 8291 `aes128gcm` Web Push with SSRF vendor-host allowlist, 1-click `tailscale serve` HTTPS enablement, scoped `nps_...` Safe-only iOS Shortcut endpoints, Multi-Mac registry (`[MAC ▾]` switcher + `[MacName]` notification tags), macOS `MediaRemote` zero-AppleScript Now Playing + Android opt-in `MediaSessionManager` track sync & remote control, RFCOMM polite yield/retry for Nothing X / Aria, and standard Bluetooth headphone battery/audio detection.
- **Notch UI & UX (`PilotSettingsView.swift`, `NotchCockpitView.swift`, `BudsNativeSections.swift`):** Extracted dedicated `⚙` Settings screen decluttering `BUDS` and `VOICE`, added `◀ 1/N ▶` multi-approval switcher + `APPROVE ALL SAFE` pill, animated 1.5s hold progress sweep + alignment haptic, inline diff blocks on Mac & mobile, and 3-step first-run onboarding card.

### D-048: Earshot 1.0 Part A — Centralized Brand Gate, Rename to Earshot & 0.x → 1.0 Migration (2026-12-06)
- **Single-Source Brand Gate:** Added `Brand.swift` (Swift), `mobile/android/res/values/strings.xml` + `Brand.java` (Android), `mobile/brand.js` (Web), and `BRAND_NAME` / `BRAND_CLI` variables in build scripts so renaming or adding a custom update domain is a one-line edit.
- **Preserved Continuity (A2):** Kept `com.nothingpilot.app`, `com.nothingpilot.mobile`, pinned APK cert, Ed25519 manifest key, `Application Support/NothingPilot/`, and `nothing-pilot.vercel.app` fallback in `Brand.updateBaseURLs` / `Brand.UPDATE_BASE_URLS`.
- **1.0 Rename & Migration (A1, A3):** Renamed app bundle to `Earshot.app` (`1.0.0` / build 8; Android `1.0.0` / vc 9), primary CLI to `earshot` with legacy `pilot` symlink emitting a once-per-day stderr notice, MCP server key to `earshot`, updater `installHelperScript` moving legacy `Nothing Pilot.app` to `~/.Trash`, idempotent `MultiAgentConfigInstaller.migrateLegacyConfigs`, and extended `scripts/test-bundle-replace.sh`. Also applied B3.2 (`android:allowBackup="false"`) and B3.3 (`usesCleartextTraffic` comment) in `AndroidManifest.xml`.

---

## Open Items / Blockers
- [x] **GitHub Repo & Issues:** Created private repo `https://github.com/shivambhotika/nothing-pilot`, pushed `main`, and seeded Phase 1–3 GitHub Milestones & Epic Issues.
- [x] **User Device Confirmation:** User has **CMF Buds** on hand for Phase 1 hardware testing.
- [x] **Issue #1 (`[NP-1..4]`):** `NothingProtocol` Swift Package (7/7 tests passing).
- [x] **Issue #2 (`[NP-5..8]`):** `Nothing Pilot.app` Notch Cockpit redesigned with Nothing Design System v3.0 + `MicLockManager`.
- [x] **Issue #3 (`[NP-9..12]`):** `AgentBridge` Swift Package (4/4 tests passing) + Claude Code hooks + `np-notify`.
- [x] **Issue #4 (`[NP-13..15]`):** `AudioEngine` Swift Package (3/3 tests passing) — A1 Spatial Earcons, A2 ANC Tap, Free Local TTS, Pinch-to-Approve.
- [x] **Phase 2 & 3 Core (`#5..#9`):** Local Voice Intent Parser, Presence Handoff, QR E2EE, Cloudflare Worker Relay, Nothing-styled Mobile AFK PWA, and iOS `ActivityKit` blueprint.

---

## Change Log
- **2026-12-04:** Initialized `nothing-pilot` repo, created `AGENTS.md`, `CONTEXT.md`, and comprehensive 3-phase `SPEC.md`.
- **2026-12-04:** Verified `/opt/homebrew/bin/gh` (needs `gh auth login`), switched issue tracking plan from Linear to GitHub Milestones & Issues (`D-007`).
- **2026-12-04:** Created private GitHub repo `shivambhotika/nothing-pilot`, pushed `main`, and created Phase 1–3 Milestones, labels, and Epic Issues.
- **2026-12-04:** Built `macos/NothingProtocol` (`Frame`, `Commands`, `DeviceCatalog`, `DeviceState`, `BluetoothTransport`, `NothingDeviceClient`, `nothing-cli`, and `NothingProtocolTests`) — 7/7 unit tests passing (`D-008`).
- **2026-12-04:** Built `macos/NothingPilotApp` (`NotchWindowController`, `NotchCockpitView`, `PilotStore`, `MicLockManager`, `NothingTheme`, `build-app.sh`) and packaged `Nothing Pilot.app` (`D-009`).
- **2026-12-05:** Installed `dominikmartn/nothing-design-skill` v3.0, redesigned Mac & Phone apps, built `AgentBridge`, `AudioEngine`, `tools/`, `relay/`, and `mobile/`, and verified full suite (`14/14` Swift unit tests + shell/JS checks + signed `Nothing Pilot.app`) (`D-010`).
- **2026-12-05:** Completed full fix-everything pass (`D-022`): repo hygiene, safety/approval hardening, HMAC-SHA256 phone auth + Android `PilotWatcherService`, background-queue media player, optimistic earbud toggles + ring safety + full persistence, plain-English Mac copy, and XcodeGen iOS project (`23/23` Swift unit tests + signed Mac app + Android APK + iOS Simulator build).
