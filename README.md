# Nothing Pilot

> A free, open-source, local-first **macOS Notch & Ambient Audio Cockpit** unifying full **Nothing & CMF** Bluetooth audio hardware control with hands-free **AI coding agent orchestration** (Claude Code, Codex, Gemini/Antigravity, Cursor, and Devin).

## Highlights
- **Full Nothing & CMF Hardware Control (`NothingProtocol`):** Native macOS `IOBluetooth` RFCOMM/SPP controller covering 20 Nothing & CMF models (Ear 1/2/2024/3/a/stick/open, Headphone 1/a, CMF Buds / Pro / Pro 2 / 2 / 2a / 2 Plus, Neckband Pro, Headphone Pro) with exponential backoff (`2s → 5s → 15s`) off the main thread.
- **True Around-the-Notch macOS App (`NothingPilotApp`):** Auto-hiding pitch-black Notch bezel UI styled with Nothing Design System v3.0, live Now Playing bar (Spotify, Apple Music, Chrome/Brave/Arc/Safari YouTube + per-app/tab volume), and Nothing/CMF-scoped Mic-Lock.
- **Safe AI Agent Bridge (`AgentBridge`):**
  - Loopback-only agent endpoints authenticated with a per-install `0600` token (`~/Library/Application Support/NothingPilot/agent-token`) and zero wildcard CORS.
  - 4-tier deterministic **Risk Classifier** (`Safe`, `Standard`, `Elevated`, `Critical`) blocking shell pipelines, redirects, subshells, `git clean -fdx`, `git push +main`, and `rm --recursive` from hands-free approval.
  - **Monitor Mode** returns `passthrough` (never synthetic `allow`) so Claude Code's normal permission prompts remain intact.
- **100% Free & Local Audio (`AudioEngine`):** Spatial Earcons (A1), Physical ANC Tap (A2), built-in Apple Neural TTS + optional local **Kokoro-82M (int8 ONNX)**, on-device `SFSpeechRecognizer` voice steering, and Earbuds-Only output guard (checks actual macOS Bluetooth audio output).
- **Phone AFK Companion (`mobile/`):** End-to-end **AES-256-GCM** encrypted payloads (`X-Pilot-Enc: 1`) + per-request **HMAC-SHA256** authentication over local Wi-Fi, Personal Hotspot (Bonjour `_nothingpilot._tcp.` + ARP auto-discovery), or auto-detected Tailscale WireGuard failover; encrypted Mac ↔ Android clipboard handoff; Quick Settings tile, Safe-only home-screen widget, Flip-to-Look, and 1-tap OTA Android updates (`mobile/android/dist/NothingPilot.apk`). On iOS/web, keep the page open to receive live alerts.

## Quick Start (macOS 14+)
```bash
# Option A: Homebrew (installs Nothing Pilot.app + `pilot` CLI)
brew install --cask shivambhotika/tap/nothing-pilot

# Option B: One-line installer (no sudo, verifies SHA-256)
curl -fsSL https://nothing-pilot.vercel.app/install | bash

# Option C: Build from source
./macos/NothingPilotApp/scripts/build-app.sh release
open "./macos/NothingPilotApp/dist/Nothing Pilot.app"
```

To uninstall Claude Code hooks cleanly:
```bash
./tools/install-claude-hooks.sh --uninstall
```

## Updating
- **In-app (v0.2.0+):** Open **VOICE → UPDATES** or click the `UPDATE` chip in the notch. Updates are Ed25519-signed and SHA-256 verified before replacing the app bundle.
- **Homebrew:** `brew upgrade --cask nothing-pilot`
- **One-line installer:** Re-run `curl -fsSL https://nothing-pilot.vercel.app/install | bash`
- **Android APK:** Install the newer `NothingPilot-0.2.0.apk` over your existing app; phone pairing is preserved.
- **Note for v0.1.0 users:** v0.1.0 was ad-hoc signed, so macOS will re-prompt once for Bluetooth, Microphone, and Speech permissions when upgrading to v0.2.0. Your hooks, `~/.local/bin/pilot` symlink, pairing key, and settings stay intact.

## Icons
Run `python3 brand/make-icons.py` to regenerate every Mac, Android, iOS, and web icon from `brand/` (needs Pillow; `iconutil` on macOS).

## Remote Access (Tailscale) & Smartwatch Notifications
- **Tailscale (optional, free, zero cloud):** If both your Mac and phone are on the same Tailscale tailnet, enter your Mac's `100.x.y.z` or MagicDNS address under **VOICE → TAILSCALE ADDRESS** so QR pairing and instant `/v1/wait` notifications work away from home Wi-Fi.
- **Wear OS & CMF Watch:** Android notifications use per-tier channels (`pilot_safe`, `pilot_standard`, `pilot_risky`, `pilot_done`) with `setLocalOnly(false)` so Wear OS watches mirror them automatically (`APPROVE`/`DENY` for Safe only; `DENY`/`OPEN` only for Standard/Elevated/Critical, enforced on the Mac bridge via `X-Pilot-Channel`). **CMF Watch caveat:** CMF Watch (RTOS) mirrors notification text from the phone via the CMF Watch app, but does not support interactive Android notification action buttons—use your phone or Mac to approve/deny.

## Protocol Attribution
Bluetooth RFCOMM framing (`0x55 0x60`, CRC-16/Modbus, UUID `aeac4a03-dff5-498f-843a-34487cf133eb`) and model capability tables reference the open-source community projects [ear-web](https://github.com/radiance-project/ear-web) and [nothing-x-mac](https://github.com/yashraut362/nothing-x-mac). UI design system references [nothing-design-skill](https://github.com/dominikmartn/nothing-design-skill).

## License
MIT — see [LICENSE](./LICENSE).
