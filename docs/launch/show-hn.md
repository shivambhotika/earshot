# Show HN Draft

## Title
Show HN: Earshot – Approve safe AI coding agent steps from your earbuds (local, open source)

## First comment (~200 words)
I built Earshot because I kept walking to the kitchen while Claude Code or Codex was running a long refactor, only to come back ten minutes later and find it sitting there waiting for me to approve `pytest`.

Earshot sits in the macOS notch and speaks pending agent tool calls into your earbuds in plain English. For safe steps (reading files, running tests, `git status`), you double-tap your earbuds to approve (with a 3-second undo window) or tap once to deny. For dangerous steps — deleting files, force-pushing, touching `.env`, production deploys — the Mac server refuses earbud, voice, widget, Shortcut, and HTTP web approvals completely. Those always require your Mac screen or an on-screen hold in the Android app.

A few design choices I cared about:
- Works with any Bluetooth headphones (AirPods, Sony, Bose, Galaxy Buds) via standard Next/Previous/Play buttons, plus native RFCOMM controls if you happen to use Nothing or CMF earbuds.
- 100% local and free: no cloud proxy, no account. Phone pairing uses a 2-minute one-time QR with an X25519 ephemeral key exchange, per-device keys stored in macOS Keychain / Android Keystore, and AES-256-GCM + HMAC-SHA256 on every request.
- Supports **9 harnesses** out of the box (Claude Code, Cursor, Codex CLI, Gemini CLI, OpenCode, Windsurf, Zed, T3 Code, Cline/Roo), plus `earshot mcp-proxy` to gate *any* MCP server, `earshot wrap` for any CLI agent (Aider, Goose), and a webhook bridge for cloud agents like Devin — all controlled through a per-harness policy engine (`GATE | WATCH | OFF`, path globs, MCP rules, 1-click `Always Allow (Safe)`).

What's still rough: there's no native iOS app yet (iPhone uses a PWA + optional Tailscale HTTPS/Web Push), and we skip Apple notarization ($99/yr) in favor of a pinned signing certificate + SHA-256 verification. Would love feedback on the security model and policy engine!
