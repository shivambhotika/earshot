# Changelog

All notable changes to Earshot (formerly Nothing Pilot) are documented here.

## v1.5.0 — "Aware": Physical & Mac Awareness + Part 0 Fixes (2026-12-09)

- **Mac Awareness Engine (Read-Only, Zero System Changes):** Central `MacAwarenessEngine` with strict priority ordering, 3-second merge rule, 1 spoken line per 2 minutes global voice cap, and full suppression during camera-on, Presenting mode, calls, Focus, and Snooze.
- **14 Awareness Capabilities:** Smart keep-awake with stale-session guard (30 min / 2 h), lid-closed / sleep wake summary, thermal & Low Power Mode heads-up, earbuds low-battery (15% / 5%) & disconnect handoff, pre-meeting approval reminder, output-device switch detection, muted-volume notch peek, welcome-back summary on unlock, unplanned camera-on quiet mode (`CAM` tag), long-wait approval escalation (2m/5m → 10m → 30m, paused in quiet modes), unplugged battery estimator, Mac restart recovery (`active-sessions.json` `0600`, copy-only resume commands), deterministic multi-monitor/clamshell notch anchoring, and 20% / 10% battery saver choice.
- **Phone & Settings:** Added `GET /v1/mac-events` (strictly redacted: no file paths, session IDs, commands, or repo names), 44 px Mac Alert Strip on phone, mobile readability floor (12 px labels, 15 px body, 16 px inputs), and Settings → Mac awareness + **Test alerts**.
- **Part 0 Bug Fixes:** Protected `~/.claude/settings.json` against invalid JSON overwrites and preserved later hooks on uninstall; optimized Codex usage watcher to check only today/yesterday folders; cleared pace-prediction samples across reset boundaries; fixed multi-display notch geometry updates.

## v1.4.0 — "How Much Is Left": Local Claude & Codex Usage in the Notch (2026-12-09)

- **Local-Only Usage Collection (Zero Network Calls):** Added `earshot statusline` (direct & `--wrap '<cmd>'` mode) for Claude Code and a defensive 64 KB tail watcher for Codex CLI (`~/.codex/sessions`), keeping only rate-limit percentages, reset timestamps, context %, and project basename — never message text.
- **Notch, Settings & Phone UI:** Dormant pill right side supports **Battery / Usage / Auto** (Auto switches at ≥ 70%, turns red at ≥ 90%); expanded Pilot tab shows the 4-line `USAGE` table with stale/reset labels and `ctx` auto-compact warning at ≥ 85%; phone shows numbers-only usage.
- **Pace Prediction & Calm Warnings:** 30-min linear burn rate warns once if you'll hit the 5-hour limit before reset, plus once-per-cycle 80%, 95%, 100% (`Switch to Codex` hint if Codex < 50%), optional `"Claude is back"` reset ping, and `earshot usage [--json]` CLI (exit code 2 at ≥ 95%).

## v1.2.0 — "After the Meeting" (Beta), Session Notes, Away Card & Per-Device Ceilings (2026-12-08)

- **Safety Fixes (1.1.3 / Part S):**
  - **Per-Device Approval Ceilings (S1):** Each paired phone's approval ceiling (`full` for Android app with on-screen hold, `safe` for web/unknown) is fixed on the Mac when you tap Allow, persisted across restarts, and enforced on every request regardless of client headers. You can lower a device's ceiling to Safe-only in Settings → Phones (never raise it).
  - **Hardened 1-for-1 Pairing Handoff (S2):** `/v1/pair/handoff` replaces the requesting device 1-for-1, inherits its approval ceiling (never higher), rejects concurrent double-handoffs (`409`), and shows a quiet notch notice (`"<device> moved to Safari"`).
  - **Beta Updater Parity (S3):** Beta channel checks both `release-beta.json` and `release.json`, verifies both Ed25519 signatures, and offers whichever is newer.
- **"After the Meeting" (Beta, off by default — Part M):**
  - Works great with Nothing Ear (note) and Granola, like any headphones. Uses Granola's official MCP connector in read-only mode through Claude Code (never reads Granola's local files directly).
  - Strict JSON validation (capped at 7 coding tasks, control characters stripped, meeting text treated strictly as untrusted quoted data), automatic retry schedule (+60s, +3m, +6m, +10m), dirty-repo confirmation on screen, and `--permission-mode default` enforced on every started session.
  - **Post-Call / Return Catch-Up:** Holds non-risky alerts during calls and delivers one calm spoken + notch catch-up summary after hang-up or return (at most once per 10 minutes).
- **Local Session Notes (off by default — Part N):** Saves redacted Markdown receipts (`YYYY-MM-DD HHmm <repo>.md`) with changed file names only — zero diff contents, env vars, or secrets — plus a **Copy as Markdown** button.
- **Shareable Away Card (Part K):** Renders 1200×675 and 1080×1080 Nothing dot-matrix PNGs (`WALKED AWAY · N TASKS DONE · SAFE STEPS FROM MY EARS`) with numbers only by default (zero repo/file/meeting names unless opted in), saved to `~/Downloads` and copied to clipboard.

## v1.1.3 — 1-for-1 Pairing Handoff, Beta Updater Parity & Earshot Release Assets (2026-12-07)

- **1-for-1 Safari Handoff Security Fix:** `/v1/pair/handoff` now binds to the requesting device ID and revokes/replaces the source browser's key on claim — preventing any paired device from silently adding an extra unauthorized device without Mac confirmation.
- **Beta Channel Always Tracks Newer Release:** Both macOS and Android updaters now compare `release-beta.json` and `release.json` when on beta and select whichever verified release is newer; `publish.sh` now advances `release-beta.json` automatically on every stable promotion.
- **Media Player & Buds Tab Polish:** Prioritized active macOS `MediaRemote` Now Playing (movies & streams in any browser tab) over paused Spotify/Music/YouTube tabs, and tucked deep Nothing/CMF hardware extras (Dual Connection, Auto-ANC, Custom EQ, Gestures) under a progressive `MORE BUDS CONTROLS` disclosure hidden when buds are disconnected.
- **Clean `shivambhotika/earshot` Assets & Docs:** Updated release manifests (`release.json` & `release-beta.json`) to point directly at `https://github.com/shivambhotika/earshot/releases/download/...`, renamed Android release APK to `Earshot-1.1.3.apk`, added a historical status banner to `SPEC.md`, and removed internal build notes from the public repo root.

## v1.1.2 — Unified Nothing Hardware UI, Calm Voice Cockpit & Plain-HTTP iOS Safari Handoff (2026-12-06)

- **Unified Nothing Red (`#D71921`) Switches & Larger Notch Icons:** Replaced mixed system blue switches and checkboxes with a single mechanical `NothingToggleStyle` across Settings, Setup, and Buds; bumped Notch header icons to `14pt` (`26×26`) and collapsed wing icons to `12–13pt` for effortless legibility; upgraded Setup footer and What's New dismiss to clean monoline icons (fixing What's New dismiss reactivity).
- **Calm 3-Group `VOICE` Tab & Truthful Ready State:** Simplified the Notch `VOICE` tab (-300 lines of clutter) into 3 clean groups (Voice Steer, Alerts & Audio, Earbud Gestures + Settings link), replaced the misleading "No agents connected yet" banner with a truthful `READY · WATCHING N TOOLS` status when tools are connected, and strictly gated Auto Noise Control on connected Nothing/CMF earbuds.
- **Reliable Plain-HTTP iOS Safari Handoff:** Added a selectable transfer link box + synchronous `execCommand("copy")` fallback so iPhone Brave/Chrome users can copy a 60s pre-approved transfer link into Safari even on plain local Wi-Fi HTTP.

## v1.1.1 — Instant iPhone Pairing, 1-Tap Safari Handoff & Deadlock Fix (2026-12-06)

- **Instant iPhone QR pairing & Brave → Safari handoff:** Fixed per-device HMAC auth for v3 QR-paired web clients (eliminating the false "unpaired" 401/426 loop), added instant `0x16` TLS-reject on the plain-HTTP LAN port (eliminating Brave/Safari's 3–6s HTTPS-First timeout), and added authenticated 1-tap `POST /v1/pair/handoff` (`OPEN IN SAFARI` / `COPY SAFARI LINK`) so non-Safari iOS browsers transfer straight into Safari for Add-to-Home-Screen without re-scanning.
- **Deadlock & responsiveness fix:** Eliminated all `DispatchQueue.main.sync` calls in `AgentBridgeServer` providers using a lock-protected `BridgeReadCache` and async paired-device refresh, plus timer coalescing (`tolerance = 2.0s`) for minimal idle battery impact.
- **Notch & Setup polish:** Prevented the Notch from popping open a duplicate QR/Allow banner while the Welcome Setup window is visible, wired the Notch gear icon directly to the standalone Settings window, and added a 1-click `UPDATE NOW` pill to the Notch update banner.

## v1.1.0 — Calm Setup, Compact Settings, Local LAN HTTPS & macOS Unlocks (2026-12-06)

- **Dedicated Welcome & Setup Window (`520×440`) & Compact Settings (`500×460`):** Replaced hidden first-run notch onboarding with a calm, centered Nothing-styled 3-step Setup window (auto-detects your installed coding tools → 5-second live prompt demo → optional phone QR + Launch at Login) and a standalone Settings window (`⌘,`) with progressive disclosure. Fixed the vanishing notch on system permission dialogs and double-click reopen.
- **Local LAN HTTPS (Name-Constrained Root CA):** Generates a local ECDSA P-256 CA cryptographically constrained via critical RFC 5280 `nameConstraints` strictly to `.local` and private RFC 1918 LAN IPs, with a 1-tap iOS `.mobileconfig` profile — no Tailscale required for local HTTPS.
- **Per-Device Headphone Controls & AirPods Head Gestures:** Hardware-gated capability model for Nothing/CMF, Samsung Galaxy Buds (clean-room RFCOMM codec), Sony WH/WF-1000XM (clean-room MDR codec), and Apple AirPods/Beats head gestures (nod = approve Safe only, shake = deny).
- **1-Click Local Git Checkpoint Undo & `.earshot.json` Guardrails:** Non-invasive `git write-tree` checkpoints before agent edits with 1-click rollback (`⌥⇧Z` or Notch/Settings button), plus per-repo `.earshot.json` policy guardrails strictly bounded by the immutable Elevated/Critical safety floor.
- **Core ML On-Demand Voice Manager (Zero App Bloat):** Auto-selects the best built-in macOS Premium/Enhanced voice at 0 MB, with an optional SHA-256-verified on-demand `.mlmodelc` voice pack manager.
- **Push-to-Steer Voice Notes & Live Multi-Mac Status Strip:** Dictate instructions straight into the agent inbox from the Mac Notch or Mobile Web App, and monitor multiple paired Macs side by side.
- **Low-Level macOS Unlocks:** Launch at Login (`SMAppService`), Auto-Keep-Awake while agents work (`IOPMAssertion`, releases automatically when idle), Call / Meeting Auto-Silence (CoreAudio mic-in-use detection for Zoom/Meet/FaceTime), Trackpad Haptics, Live Menu Bar pending counter, Global Hotkeys (`⌥⇧Y` Safe approve / `⌥⇧N` deny / `⌥⇧Z` undo), 1-click macOS Permissions deep links, Presentation Mode (pause & redact), inline 4-line diff fallback, and a "While You Were Away" receipt log.

## v1.0.0 — Introducing Earshot (2026-12-06)

- **Nothing Pilot is now Earshot.** *Walk away from your desk. Your AI agents keep working.* Existing 0.x installs update cleanly: `Nothing Pilot.app` is moved to your Trash, your hooks migrate automatically to `earshot` (with a `pilot` symlink kept for compatibility), and your already-paired phones stay connected.
- **One-time pairing QR:** Pairing codes now expire after 2 minutes, work once, never contain your long-term key, ask you to tap Allow on your Mac screen, and are hidden from screen recordings.
- **Mac Keychain secret storage:** Pairing keys now live in your Mac's local Keychain (never synced to iCloud) instead of a plain file on disk.
- **Pinned-certificate `.zip` & verified installer:** Ships as `Earshot-1.0.0.zip` signed inside-out with our existing pinned certificate, with SHA-256 + certificate-fingerprint verification in `install.sh` and the in-app updater, plus a clean `./scripts/build-from-source.sh` script.
- **Simpler setup in under 2 minutes:** Three-step first run (Connect your agents → Try a Safe `echo hello` test approval → optional Phone QR with a plain Skip), Basic vs. Advanced Settings, clear support for any Bluetooth headphones (AirPods, Sony, Bose, Galaxy Buds) alongside full Nothing & CMF controls, 10-check `earshot doctor`, and clean `earshot uninstall`.
- **Universal coding harness coverage & per-harness policies:** Native hooks & MCP for **9 harnesses** (Claude Code, Cursor, Codex CLI, Gemini CLI, OpenCode, Windsurf, Zed, T3 Code, Cline/Roo), `earshot mcp-proxy` for any MCP server, `earshot wrap` for any CLI agent (Aider, Goose), an external webhook bridge (`/v1/approvals/external` for Devin / cloud agents), per-harness `GATE | WATCH | OFF` modes, custom tool/path/MCP rules, 1-click `Always Allow (Safe)` on Mac and mobile, and RAM-only X25519 forward-secret sessions (`/v1/session/handshake`).

## v0.3.0 — Universal Multi-Agent Hooks, iPhone Web Push, Multi-Mac & Notch UX Overhaul (2026-12-06)

### Universal Agent Workflows & Rich Context
- **Native Swift MCP Server (`pilot mcp`):** Replaced Python startup overhead with a compiled Swift JSON-RPC 2.0 stdio MCP server (`<5 ms` cold start, zero Python dependency) for Claude Code, Cursor, OpenAI Codex, Gemini CLI, Windsurf, and Zed.
- **Deterministic Hooks for Claude Code, Cursor, Codex & Gemini CLI (`pilot hooks install --agent all`):** Added first-class lifecycle hook runners (`pilot hook <claude|cursor|codex|gemini> <event>`) and non-destructive config installers with timestamped backups (`--project` or `--global`).
- **Syntax-Tinted Diff Previews (`diffPreview`):** File-edit approvals (`Edit`, `MultiEdit`, `Write`) now render inline `-` / `+` code diffs in the Mac Notch and Phone Companion, cryptographically bound into the S7 `shown` approval digest.
- **1-Click `FOCUS SESSION` Window Jump:** Jump straight from an approval card or active session row to the exact Ghostty, iTerm2, Warp, Terminal, Cursor, VS Code, Windsurf, or Zed window where your agent is waiting.
- **Next-Turn Queued Steering Inbox (`/v1/inbox`):** Queue follow-up instructions from your Phone, Voice, or Mac Notch even when no approval is blocking — delivered automatically on the agent's next hook or `pilot_check_inbox` check.

### Interoperability: iPhone Parity, Multi-Mac, Media & Bluetooth
- **iPhone Web Push (RFC 8030 VAPID + RFC 8291 `aes128gcm`) & Shortcuts:** Added standards-compliant encrypted Web Push notifications directly from your Mac over Tailscale HTTPS (`1-click ENABLE HTTPS` in Settings + SSRF-hardened vendor push gateway allowlist) plus scoped Safe-only iOS Shortcut endpoints (`/v1/shortcuts/approve-safe`, `/v1/shortcuts/handoff`) for Action Button / Back Tap.
- **Two Macs, One Phone (`PairedMacPolicy`):** Pair up to 6 Macs on Android or Web, switch instantly with the `[MAC ▾]` header pill, and see `[MacName]` prefixes on notifications when multiple Macs are paired.
- **Zero-AppleScript MediaRemote & Bidirectional Phone Media:** Added dynamic macOS `MediaRemote` Now Playing fallback (works across Firefox, Podcasts, Tidal, and browsers without Apple Events prompts) plus opt-in Android `MediaSessionManager` track/artist sync and remote Mac → Phone play/pause/skip.
- **Nothing X / Aria Coexistence & Universal Bluetooth Headphones:** Added 1-click RFCOMM yield with polite auto-reconnect when Nothing X / Aria opens, plus automatic CoreAudio/IORegistry detection & battery display for AirPods, Sony, Bose, and any Bluetooth headphones.

### Notch UI & UX Overhaul
- **Dedicated `⚙` Settings Screen:** Moved one-time preferences, agent integrations, network trust, Tailscale HTTPS, Shortcuts, paired phones, and updates out of `BUDS` and `VOICE` into a clean `SETTINGS` view so all three Notch tabs stay clutter-free.
- **Multi-Approval Switcher (`◀ 1/N ▶`) & `APPROVE ALL SAFE` Pill:** Cycle multiple waiting approvals or clear Safe items directly from the top pinned card.
- **Tactile 1.5s Hold Progress Fill & 3-Step Onboarding:** Added a smooth Nothing-red progress fill + alignment haptic on Elevated/Critical holds and a dismissible 3-step first-run setup card.

## v0.2.4 — Mesh Security Fixes & Non-Intrusive Defaults (2026-12-05)

### Security Fixes (Bridge v2)
- **Mutual Mac Proof (`X-Pilot-Proof`, S1):** Every Mac reply — including `204 No Content` from `/v1/wait` — now proves knowledge of the pairing key over a per-request client nonce, status code, and body SHA-256. Android rejects any host without a valid proof before updating state or saving `mac_host`.
- **Mandatory AES-256-GCM Encryption & HKDF Key Separation (S2):** Derived separate `k_sig`, `k_enc`, `k_mac_proof`, and `k_push` keys via HKDF-SHA256; canonical v2 signatures now cover query string, channel, encryption flag, nonce, and body SHA-256 so headers cannot be stripped. Android refuses plaintext once it sees a v2 Mac; older 0.2.0–0.2.3 clients have a 30-day grace window on trusted networks only (never on `PUBLIC` networks).
- **Plain-HTTP Web App Restricted to Safe-Only (S3):** Plain-HTTP browser sessions send `X-Pilot-Channel: web` and cannot approve Elevated or Critical commands (`403` → `APPROVE ON YOUR MAC OR ANDROID APP`). Full approvals require the Android app, the Mac notch, or HTTPS via `tailscale serve`.
- **Anonymous Bonjour & Network Trust Labels (S4, Part 2.4):** Bonjour advertises an opaque `np-<8 hex>` ID only when at least one device is paired and the current network is marked `HOME` or `WORK` (keyed by `sha256(gatewayMAC + subnet)` with zero Location permission; unknown networks default to `PUBLIC`).
- **Hotspot-Only ARP Probing (S5):** Android only inspects `/proc/net/arp` when the phone itself is hosting an active hotspot or tether subnet.
- **Explicit Handoff Card — No Auto-Clipboard (S6):** Incoming phone handoff text never overwrites your Mac clipboard automatically; Pilot shows a notch card with `COPY` / `DISMISS`, flags shell-command-like text, expires items after 10 minutes, and rate-limits to 10/min.
- **Binding Approval Text Digest (`shown`, S7):** Android sends the SHA-256 of the exact tier, summary, and command shown to the user; Mac rejects with `409 changed` on mismatch.
- **Per-Device Keys & Android Keystore Wrapping (S8):** Paired devices migrate cleanly to per-device keys with individual `REMOVE` in Mac Settings; Android wraps pairing and device keys with AndroidKeyStore AES-256-GCM.
- **Beta Update Channel (S9):** Added `Stable / Beta` channel switcher on Mac and Android (`/release-beta.json`) and a 24-hour beta bake gate in `publish.sh`.

### Core Network & Continuity
- **Ordered Endpoints & Tailscale MagicDNS (Part 2.1–2.2):** `/v1/state` returns ordered `endpoints` (`lan`, anonymous `bonjour`, `tailscale`, `tailscale-magicdns`) plus a one-click `tailscale serve` copy helper.
- **Tailscale-Only Away Signal (Part 2.3):** When your phone is connected only over Tailscale (not local LAN), Pilot treats you as away sooner without waiting for the idle timer.

### Non-Intrusive Defaults & Tester Feedback Fixes
Based on real-world testing, **Mic Lock, Shoulder Tap, and per-turn completion sounds are now off by default** (existing installs that never explicitly turned them on are migrated automatically with a one-time notice):
- **Mic Lock (Opt-In, Safe Window):** Only runs within 5 seconds of your Nothing/CMF buds connecting (matched strictly by Bluetooth MAC address, never generic `"buds"`), skips active calls/recordings, and shows a 3-second `UNDO` chip.
- **Fast Native Swift Claude Hook:** Replaced the Python hook with compiled `pilot hook claude` (`PreToolUse` p95 4.2 ms; `Stop` on 50 MB transcripts p95 15.1 ms).
- **Terminal-Only Claude Scoping:** Only terminal Claude Code sessions are gated by default; other apps built on Claude Code (such as T3 Code, Moshi, or SDK apps) stay watch-only unless you opt in via Settings. `install-claude-hooks.sh` also offers global vs. per-project installation.
- **Smarter Done Sounds & Experimental Shoulder Tap:** Done sounds default to long tasks (≥60 s) with 30 s coalescing; Shoulder Tap only triggers on Elevated/Critical approvals while already in ANC (max once per 2 min) and cancels its restore if you change noise mode mid-pulse.
- **Reliable Local Kokoro TTS:** Uses offline `kokoro-venv` first with a persistent worker and clear `[KOKORO UNAVAILABLE — USING MAC VOICE]` fallback chip.

## v0.2.3 — Battery Optimizations & Conflict Hardening (2026-12-05)

### Battery & Resource Efficiency
- **Mac Lock-Screen Media Poll Pause:** `MediaControlManager` now skips AppleScript polling whenever your Mac screen is locked (drops idle CPU to near-zero).
- **Removed Redundant 5s Network Scan:** `PilotStore` now relies on event-driven `NWPathMonitor` for Wi-Fi/Hotspot IP updates instead of calling `getifaddrs` every 5 seconds.
- **Android 60s Offline Backoff & Discovery Throttle:** `PilotWatcherService` now backs off up to 60s when away from your Mac and rate-limits mDNS/ARP discovery to once per 60s (while still triggering immediately on Wi-Fi/Hotspot switches).

### Feature Conflict Hardening
- **Notch Media Keys vs. Earbud Pinch Guard:** Explicit clicks on the Notch media bar briefly suppress `PinchApprovalController` (350 ms) so synthetic HID media keys can never accidentally trigger an earbud approval/deny while an approval is waiting.
- **Auto Noise Control vs. Shoulder Tap Guard:** `AutoANCPolicy` pauses evaluation for 3.5s during a Shoulder Tap Transparency pulse so it is never mistaken for a manual user ANC override.

## v0.2.2 — End-to-End Encrypted Mesh & Cross-Platform Handoff (2026-12-05)

### End-to-End Encryption & Mesh Continuity
- **AES-256-GCM Payload Encryption (`X-Pilot-Enc: 1`):** Added optional AES-256-GCM payload encryption for Mac ↔ Android traffic using the pairing key. *(Correction: in 0.2.2–0.2.3 encryption was optional and `X-Pilot-Enc` was not covered by the signature, so an active network attacker could strip it; mandatory encryption with HKDF key separation and mutual Mac proof shipped in **v0.2.4**.)*
- **Auto-Detected Tailscale Mesh:** Mac automatically detects active Tailscale `utun*` (`100.64.0.0/10`) IPv4 addresses and supports automatic LAN ↔ Hotspot ↔ Tailscale failover on Android.
- **Encrypted Cross-Platform Handoff (`POST/GET /v1/handoff`):** Send clipboard text or links between Mac and Android over the encrypted mesh (max 8 KB, never executes commands or approves actions).
- **Smart Dual-Device Audio Pause:** Automatically pauses Mac media when your paired Android phone starts playing audio over Dual Connection so two streams never overlap.

## v0.2.1 — Hotspot & Wi-Fi Continuity + Universal Media (2026-12-05)

### Hotspot & Seamless Wi-Fi Switching (Zero Re-Pairing)
- **Bonjour / mDNS Discovery (`_nothingpilot._tcp.`):** Mac broadcasts its live address across Wi-Fi, iOS/Android Personal Hotspots, and USB tethering; Android `PilotWatcherService` automatically rediscovers your Mac on any new Wi-Fi network or Hotspot using `NsdManager`. *(Correction: 0.2.1–0.2.3 verified only the phone's request signature, not the Mac's identity; mutual Mac proof verification shipped in **v0.2.4**.)*
- **Hotspot ARP Fallback & Instant Switch:** When a phone Hotspot blocks multicast, Android probes active local ARP peers + optional Tailscale fallback and reloads seamlessly (`ConnectivityManager.NetworkCallback` + `NWPathMonitor` on Mac).
- **Smart Mac Interface Selection:** Prioritizes active Wi-Fi/Hotspot (`en0`), USB tether (`en1..en9`), Internet Sharing (`bridge100`), and Tailscale (`100.64.0.0/10`) while ignoring `awdl0`/`llw0`/`169.254.*`.

### Universal Media & Dual-Device Continuity
- **All Major Platforms & Browsers:** Added VLC and QuickTime Player alongside Spotify & Apple Music, added Microsoft Edge alongside Chrome/Arc/Brave/Safari, expanded browser media support (YouTube/Shorts/Live, YouTube Music, Spotify Web, Apple Music Web, Netflix, Prime Video, Disney+/Hotstar, Twitch, SoundCloud, TIDAL, Bandcamp, Deezer, Vimeo, Podcasts, Loom), and now scans all tabs across all windows to pick whichever tab is actually playing.
- **No More Greyed-Out Controls:** Play/Pause/Next/Prev automatically fall back to native macOS HID media keys even if "Allow JavaScript from Apple Events" is off, and volume falls back cleanly to system output volume.
- **Dual-Device Phone Media:** When your buds are on Dual Connection and playing audio from your paired Android phone while your Mac is idle, the Mac notch live media bar shows `PLAYING ON PHONE · DUAL LINK`.

## v0.2.0 — Nothing-Native Update (2026-12-05)

### Buds & Hardware Controls (Mac)
- **Custom 3-band EQ:** Dot-track BASS, MID, and TREBLE sliders (−6 to +6 dB) with 300 ms write throttling, read-back verification (`[SAVED]`), hold-to-compare `FLAT` (with 10 s failsafe), local `eq-presets.json` (`VOICE`, `FOCUS`, `FLAT` + up to 20 user presets), and strict `np-eq:1:` share/import strings.
- **Dual Connection:** Toggle dual connection (with restart warning) and view/connect/disconnect paired devices on verified CMF models (`THIS MAC` is never disconnectable).
- **Bud Gestures (View Only):** Inspect current pinch/tap mappings read-only on verified CMF models; writes remain disabled until captured on physical hardware.
- **Save & Restore Setup:** One-click snapshot of your current noise mode, EQ preset, custom bands, Ultra Bass, low-latency, and in-ear detection.
- **Auto Noise Control (Off by Default):** Optional automatic ANC rules (`MEETING` > `FOCUS` 25/50/90m > `LONG RUN`) with strict user-always-wins override, 30 s rate limit, TTS/recording deferral, and exact mode restore.
- **CLI Parity:** Added `pilot buds eq`, `pilot buds gestures`, `pilot notes`, and `pilot --version`.

### Phone & Android Companion
- **Quick Settings Tile:** One-glance status (`N waiting`, `Clear`, `Snoozed 30m`, `Mac offline`) that opens Pilot safely with lock-screen `unlockAndRun` — never approves or denies.
- **Home-Screen Widget (2×2 & 4×2):** Shows presence, buds battery, active agents, pending count, stale badge (`UPDATED Xm AGO`), `OPEN`, `SNOOZE 30M`, and `APPROVE` strictly for Safe items with summary visible (hidden in counts-only privacy mode).
- **Flip-to-Look:** Battery-safe accelerometer watcher active only while approvals are pending; flipping face-up re-posts a heads-up notification (never approves).
- **Android Version Continuity:** Aligned `versionName` to `0.2.0` (`versionCode` 3) with pure `versionCode` update checks and pinned APK signing certificate checks in `release.sh`.

### Mac Extras & Updates
- **Voice Notes:** Local `~/Library/Application Support/NothingPilot/notes/YYYY-MM-DD.md` (`0600`) capture — guaranteed never to approve or deny even if you say "approve" or "yes".
- **Earcon Packs:** Choose `PILOT`, `CLASSIC`, or `OFF` synthesized sound cues.
- **Signed In-App Updates:** Opt-in-by-default plain GET check for `release.json` + Ed25519 `release.json.sig` (no identifiers, Homebrew-aware, SHA-256 + signer continuity verified before swap).
- **Single-Instance Guard:** Prevents duplicate menu bar icons when launching a second copy.
- **Note for v0.1.0 updaters:** Because v0.1.0 was ad-hoc signed, macOS will re-prompt once for Bluetooth, Microphone, and Speech permissions when upgrading to 0.2.0.

### Safety
- Every non-screen surface (`notification`, `widget`, `tile`, `watch`, `glyph`) is server-enforced via HMAC-bound `X-Pilot-Channel` headers: Elevated and Critical approvals can only be approved on screen in the Mac notch or the phone app's full approval card (`403 needs_screen` otherwise).
- Every buds write opcode cites `nothing-x-mac` or `ear-web` and is gated per model by a capability flag defaulting to `false`.

## v0.1.0 — Initial Public Release (2026-12-05)

- **Mac Notch Cockpit:** Native macOS SwiftUI notch overlay (`PILOT` / `BUDS` / `VOICE` tabs), menu bar controls, live media bar, and `MicLockManager`.
- **Agent Approvals & Voice:** Claude Code, Codex, and MCP hooks with Safe / Standard / Elevated / Critical risk classification, Touch ID for Critical, local TTS/STT, spatial earcons, and earbud tap/pinch approvals.
- **Nothing & CMF Buds:** Native IOBluetooth RFCOMM transport for battery, ANC/Transparency, EQ presets, Ultra Bass, low-latency, in-ear detection, and ring-to-find.
- **Phone Companion & CLI:** QR-paired HMAC-SHA256 local bridge (`/v1/wait` long-poll), Android APK with foreground watcher & Glyph reflection support, standalone `pilot` CLI, and Homebrew tap (`shivambhotika/tap/nothing-pilot`).
