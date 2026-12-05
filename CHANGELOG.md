# Changelog

All notable changes to Nothing Pilot are documented here.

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
- **AES-256-GCM Payload Encryption (`X-Pilot-Enc: 1`):** Encrypts all Mac ↔ Android payloads (approvals, state snapshots, snooze, phone media, handoff) with Encrypt-then-MAC using your existing 256-bit `pairingKey` — zero plaintext even on untrusted public Wi-Fi, with full backwards compatibility for v0.2.0/v0.2.1 clients.
- **Auto-Detected Tailscale Mesh:** Mac automatically detects active Tailscale `utun*` (`100.64.0.0/10`) IPv4 addresses and supports automatic LAN ↔ Hotspot ↔ Tailscale failover on Android.
- **Encrypted Cross-Platform Handoff (`POST/GET /v1/handoff`):** Send clipboard text or links between Mac and Android over the encrypted mesh (max 8 KB, never executes commands or approves actions).
- **Smart Dual-Device Audio Pause:** Automatically pauses Mac media when your paired Android phone starts playing audio over Dual Connection so two streams never overlap.

## v0.2.1 — Hotspot & Wi-Fi Continuity + Universal Media (2026-12-05)

### Hotspot & Seamless Wi-Fi Switching (Zero Re-Pairing)
- **Bonjour / mDNS Discovery (`_nothingpilot._tcp.`):** Mac broadcasts its live address across Wi-Fi, iOS/Android Personal Hotspots, and USB tethering; Android `PilotWatcherService` automatically rediscovers your Mac on any new Wi-Fi network or Hotspot using `NsdManager`, verified strictly with your existing HMAC `pairing_key`.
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
