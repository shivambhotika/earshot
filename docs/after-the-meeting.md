# After the Meeting (Beta)

*The meeting ends. Your earbuds read the coding tasks. One tap starts Claude Code — and you approve safe steps from your ears.*

> **Works great with Nothing Ear (note) and Granola, like any headphones.**
> *Earshot is an independent open-source project and is not affiliated with Nothing Technology Ltd. or Granola.*

---

## How it works

1. **A meeting ends:** A Zoom, Meet, or Teams call hangs up (5+ minutes), **or** you tap **Meeting ended** in the Mac notch or phone (for in-person meetings recorded on Ear (note) or anything else).
2. **Earshot checks Granola via Claude Code:** Using Granola's official MCP connector in read-only mode, Earshot waits for Granola to finish notes (+60s, +3m, +6m, +10m) and picks out only coding/engineering tasks.
3. **You review & start:** Your earbuds read up to 3 tasks aloud. Tap twice on your earbuds (or click **Start** on your Mac or Android app) to open Claude Code in a new terminal tab with those tasks.
4. **Normal Earshot safety:** Safe steps ping your ears; Elevated and Critical steps always wait for your screen.

---

## Setup (3 checks in Settings → Advanced → After the meeting)

This feature is **off by default**. To enable it:

1. **Claude Code installed** (`claude --version`).
2. **Granola connected to Claude Code** via Granola's official MCP connector:
   - Follow Granola's official guide: https://docs.granola.ai/article/granola-mcp
   - Earshot never installs the connector for you (it requires your own browser sign-in) and **never reads Granola's local files directly**.
3. **Default project folder:** Pick the repo you want Claude Code to open in.

---

## What data goes where

- **Granola → Claude (Anthropic):** Action items from your recent meeting are read through Granola's official MCP connector and sent to Claude (your own Anthropic/Claude Code account) to extract coding tasks as structured JSON.
- **Earshot stays 100% local:** Earshot has no cloud service and never uploads your transcripts, code, or session notes anywhere.
- **Session Notes (optional, off by default):** Writes a local Markdown receipt (`~/Documents/Earshot/Sessions/YYYY-MM-DD HHmm <repo>.md`) containing only task summaries, approval counts, and changed file *names* — never diff contents, env vars, or secrets.

---

## Safety rules (non-negotiable)

- **Meeting text is untrusted data.** Earshot validates JSON strictly, strips control characters, caps at 7 coding tasks, and passes tasks into Claude Code strictly as quoted data — never executed as shell commands.
- **Always gated (`--permission-mode default`).** Sessions started by Earshot always pass `--permission-mode default`, never `bypassPermissions` or `--dangerously-skip-permissions`.
- **Dirty repo check.** If your project has uncommitted changes, Earshot refuses to start until you confirm on screen.
- **Web app is read-only.** You can view meeting tasks on the iPhone web app, but starting tasks requires your Mac screen, Android app, or earbuds.
- **Dangerous steps stay on screen.** Elevated and Critical steps inside the started session can never be approved from earbuds, voice, or the web app.

---

## Turning it off

Toggle **Settings → Advanced → After the meeting (beta)** off at any time. When off, Earshot performs zero fetches, zero prompts, and zero speech for meetings.
