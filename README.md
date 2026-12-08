# Earshot

*Walk away from your desk. Your AI agents keep working.*

![Earshot 60-second demo](site/assets/demo-poster.svg)

Earshot tells you in your earbuds when Claude Code, Codex, Cursor or Gemini needs you. Approve safe steps with a tap on your earbuds, from your phone, from the Mac notch, or from the Windows floating HUD pill. Dangerous steps always need your screen. Free, open source, and runs locally on **macOS 14+** and **Windows 10/11**.

## Install (macOS 14+)

**Option 1 — One command** ([read the script first](https://tryearshot.vercel.app/install.sh)):

```bash
curl -fsSL https://tryearshot.vercel.app/install.sh | bash
```

**Option 2 — Manual zip:** Download `Earshot-1.1.3.zip` from [GitHub Releases](https://github.com/shivambhotika/earshot/releases), drag `Earshot.app` to `/Applications`, then open **System Settings → Privacy & Security → Open Anyway** (macOS 15+ no longer supports right-click → Open for unnotarized apps).

**Option 3 — Build from source** (requires only Xcode Command Line Tools):

```bash
git clone https://github.com/shivambhotika/earshot.git
cd earshot
./scripts/build-from-source.sh
```

*(Homebrew is skipped in 1.0 because Homebrew deprecated `--no-quarantine`, so an unnotarized third-party cask still hits Gatekeeper instead of opening cleanly.)*

## Install (Windows 10/11)

**Option 1 — One command in PowerShell** ([read the script first](https://tryearshot.vercel.app/install.ps1)):

```powershell
irm https://tryearshot.vercel.app/install.ps1 | iex
```

**Option 2 — Manual download:** Download `Earshot-1.2.0-windows-x64.zip` (portable) or `Earshot-1.2.0-windows-x64-setup.exe` (installer) from [GitHub Releases](https://github.com/shivambhotika/earshot/releases). *(If Windows Defender SmartScreen prompts on first run because Earshot is free and indie-distributed, click **More info → Run anyway**.)*

**Option 3 — Build from source** (Rust + Tauri v2):

```powershell
git clone https://github.com/shivambhotika/earshot.git
cd earshot\windows\src-tauri
cargo test
cargo tauri build
```

## Quick start (3 steps, under 2 minutes)

1. **Connect your agents:** Open Earshot and turn on hooks for Claude Code, Codex, Cursor, or Gemini CLI (global or per-project).
2. **Try it:** Tap **Try it** to send a Safe test approval (`echo hello`) and approve it from your earbuds or the Mac notch.
3. **Phone (optional):** Open the one-time QR code to pair your Android phone or iPhone web app — or click **Skip**.

## After the meeting (beta, opt-in)

Works great with Nothing Ear (note) and Granola, like any headphones. When a call ends (or when you tap **Meeting ended**), Earshot reads your coding tasks via Granola's official MCP connector in Claude Code, starts Claude Code in normal permission mode (`--permission-mode default`), and lets you approve safe steps from your ears while keeping risky steps on screen. See [docs/after-the-meeting.md](docs/after-the-meeting.md).

## The safety rule

**Dangerous steps never get approved from your ears.**

- **Safe** (reads, tests, `git status`) — earbuds, notch, phone, or Shortcut.
- **Moderate** (edits, local builds, local commits) — earbuds (double-tap + 3s undo), notch, or phone app.
- **Elevated** (deletes, `git push`, global installs) — Mac screen or Android on-screen hold only.
- **Critical** (`rm -rf`, force-push, prod deploys, `.env`/keys) — Mac screen (+ optional Touch ID) or Android on-screen hold only.

## Works with

- **Every AI coding harness (4 adapter layers):**
  - **Native hooks & MCP (9 harnesses):** Claude Code, Cursor, Codex CLI, Gemini CLI, OpenCode, Windsurf, Zed, T3 Code, and Cline/Roo (`earshot hooks install --agent all`).
  - **Any MCP server:** `earshot mcp-proxy --name postgres -- <mcp-server-cmd>` gates individual MCP `tools/call` frames.
  - **Any CLI agent:** `earshot wrap --harness Aider -- aider` intercepts sensitive shell commands with zero hooks or MCP required.
  - **Cloud / external agents:** `POST /v1/approvals/external` webhook bridge (Devin, Copilot Coding Agent, custom agents) with a scoped `0600` token and SSRF-protected callbacks.
- **Per-harness granular policies:** Individual `GATE | WATCH | OFF` modes, presets (`Strict`, `Balanced`, `Hands-free Safe`), custom tool/command/path-glob/MCP rules, and 1-click `Always Allow (Safe)` on Mac and phone — always enforcing the Elevated/Critical safety floor.
- **Any Bluetooth headphones:** AirPods, Sony, Bose, Galaxy Buds (Next = approve, Previous = deny, Play/Pause = repeat).
- **Nothing & CMF earbuds:** also full hardware controls (ANC, EQ, gestures, battery, in-ear detection).
- **Phones:** native Android app & iPhone web app (optional Tailscale HTTPS + Web Push + forward-secret X25519 sessions).

## Security & Verification

Earshot is a free open-source project and is **not** notarized by Apple (\$99/yr). Every release is signed with the same pinned certificate and Ed25519-signed manifest:
- **Pinned macOS cert SHA-256:** `4da8c01d8f0eb78a4248c09bf732f9a8a3813d6a4c45b4ad980cf5350951070b`
- **Pinned Android cert SHA-256:** `4dde1a14732c3905569673be49b5b44be5578cf5321cc25a5ce3eb8909bc275e`

Phone pairing uses a 2-minute one-time QR with X25519 ephemeral key exchange, per-device keys in macOS Keychain, Windows DPAPI, and Android Keystore, HMAC-SHA256 authentication, and AES-256-GCM encryption. Read [SECURITY.md](SECURITY.md) or the [Security page](https://tryearshot.vercel.app/security).

## Tests

```bash
(cd macos/NothingProtocol && swift test)
(cd macos/AgentBridge && swift test)
(cd macos/AudioEngine && swift test)
(cd macos/PilotCLI && swift test)
(cd windows/src-tauri && cargo test)
bash mobile/android/test-logic.sh
```

See [docs/RELEASING.md](docs/RELEASING.md) for signing and release packaging.

## Uninstall

```bash
earshot uninstall
```

Removes Earshot's hook and MCP entries (with backups), CLI symlinks, and Login Item without touching your other config entries.

## Contributing & License

Pull requests and issues are welcome! Licensed under the [MIT License](LICENSE).

---

*Earshot is an independent open-source project and is not affiliated with Nothing Technology Ltd. or Granola.*
