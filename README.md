# Earshot

*Walk away from your desk. Your AI agents keep working.*

![Earshot 60-second demo](site/assets/demo-poster.svg)

Earshot tells you in your earbuds when Claude Code, Codex, Cursor or Gemini needs you. Approve safe steps with a tap on your earbuds, from your phone, or from the Mac notch. Dangerous steps always need your screen. Free, open source, and runs on your own Mac.

## Install (macOS 14+)

```bash
brew install --cask shivambhotika/earshot/earshot
```

Or download `Earshot-1.0.0.dmg` from [GitHub Releases](https://github.com/shivambhotika/nothing-pilot/releases), or run:

```bash
curl -fsSL https://nothing-pilot.vercel.app/install | bash
```

## Quick start (3 steps, under 2 minutes)

1. **Connect your agents:** Open Earshot and turn on hooks for Claude Code, Codex, Cursor, or Gemini CLI (global or per-project).
2. **Try it:** Tap **Try it** to send a Safe test approval (`echo hello`) and approve it from your earbuds or the Mac notch.
3. **Phone (optional):** Open the one-time QR code to pair your Android phone or iPhone web app — or click **Skip**.

## The safety rule

**Dangerous steps never get approved from your ears.**

- **Safe** (reads, tests, `git status`) — earbuds, notch, phone, or Shortcut.
- **Moderate** (edits, local builds, local commits) — earbuds (double-tap + 3s undo), notch, or phone app.
- **Elevated** (deletes, `git push`, global installs) — Mac screen or Android on-screen hold only.
- **Critical** (`rm -rf`, force-push, prod deploys, `.env`/keys) — Mac screen (+ optional Touch ID) or Android on-screen hold only.

## Works with

- **AI agents:** Claude Code, OpenAI Codex CLI, Cursor, Gemini CLI (`earshot hooks`, `earshot mcp`).
- **Any Bluetooth headphones:** AirPods, Sony, Bose, Galaxy Buds (Next = approve, Previous = deny, Play/Pause = repeat).
- **Nothing & CMF earbuds:** also full hardware controls (ANC, EQ, gestures, battery, in-ear detection).
- **Phones:** native Android app & iPhone web app (optional Tailscale HTTPS + Web Push).

## Security

Everything runs locally on your Mac. Phone pairing uses a 2-minute one-time QR with X25519 ephemeral key exchange, per-device keys in macOS Keychain & Android Keystore, HMAC-SHA256 authentication, and AES-256-GCM encryption. Read [SECURITY.md](SECURITY.md) or the [Security page](https://nothing-pilot.vercel.app/security).

## Build from source

```bash
# macOS app + CLI
./macos/NothingPilotApp/scripts/build-app.sh debug

# Unit tests
(cd macos/NothingProtocol && swift test)
(cd macos/AgentBridge && swift test)
(cd macos/AudioEngine && swift test)
(cd macos/PilotCLI && swift test)
bash mobile/android/test-logic.sh
```

See [docs/RELEASING.md](docs/RELEASING.md) for signing, notarization, and release packaging.

## Uninstall

```bash
earshot uninstall
```

Removes Earshot's hook and MCP entries (with backups), CLI symlinks, and Login Item without touching your other config entries.

## Contributing & License

Pull requests and issues are welcome! Licensed under the [MIT License](LICENSE).

---

*Earshot is an independent open-source project and is not affiliated with Nothing Technology Ltd.*
