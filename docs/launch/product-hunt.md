# Product Hunt Draft

## Tagline (58 chars — ≤60)
Walk away from your desk. Your AI agents keep working.

## Description (247 chars — ≤260)
Earshot tells you in your earbuds when Claude Code, Codex, Cursor or Gemini needs you. Approve safe steps with a tap on your earbuds, phone, or Mac notch. Dangerous steps always need your screen. Free, open source, and runs locally on your Mac.

## Maker's first comment
Hey Product Hunt!

If you use Claude Code, Codex, Cursor, or Gemini CLI, you know the feeling: you kick off a big task, get up to stretch or grab coffee, and come back to find your agent stuck waiting on `npm test`.

We built **Earshot** so you can step away without babysitting your terminal — and without giving an agent blind auto-approve:

1. **Any Bluetooth headphones work:** AirPods, Sony, Bose, Galaxy Buds — double-tap Next to approve safe steps (with a 3-second undo), Previous to deny, Play/Pause to repeat. (Nothing & CMF earbuds also unlock full ANC, EQ, gestures, and battery controls.)
2. **Hard safety line:** Elevated and Critical actions (`rm -rf`, `git push --force`, production deploys, `.env`/keys) can *never* be approved from earbuds, voice, widgets, or Shortcuts. They always require your Mac screen or an on-screen hold in the Android app.
3. **Free, open source, and local:** No account, no cloud server, no subscription. Phone pairing uses a 2-minute one-time QR with X25519 key exchange and per-device keys in macOS Keychain & Android Keystore.

Everything is MIT-licensed and installs in under two minutes with one command, a zip download, or `./scripts/build-from-source.sh`. Would love to hear which agents and headphones you're running!
