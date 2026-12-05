#!/usr/bin/env bash
# Safely installs or uninstalls Nothing Pilot hooks in Claude Code settings.
# Tester Fixes #2 & #3:
# - Offers scope choice: --global (~/.claude/settings.json) or --project (.claude/settings.local.json).
# - Discloses clearly: only Claude Code terminal CLI sessions are gated; other apps built on
#   Claude Code (T3 Code, Moshi, SDK apps) are watch-only unless enabled in Settings.
# - Creates a timestamped backup before every modification and refuses invalid JSON.
# - Supports `--uninstall` for clean removal.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK_SCRIPT="$SCRIPT_DIR/claude-hook.sh"
ACTION="install"
SCOPE=""

for arg in "$@"; do
  case "$arg" in
    --uninstall) ACTION="--uninstall" ;;
    --global) SCOPE="global" ;;
    --project) SCOPE="project" ;;
    install) ACTION="install" ;;
    -h|--help)
      echo "Usage: install-claude-hooks.sh [--global | --project] [--uninstall]"
      exit 0
      ;;
  esac
done

if [[ -z "$SCOPE" ]]; then
  if [[ "$ACTION" == "install" && -t 0 ]]; then
    echo "Nothing Pilot hooks for Claude Code:"
    echo "  Note: Only Claude Code terminal sessions are gated by default."
    echo "  Other apps built on Claude Code (e.g. T3 Code, Moshi) are watch-only unless opted in via Settings."
    echo ""
    echo "Where should hooks be installed?"
    echo "  [1] All Claude Code sessions (~/.claude/settings.json) [default]"
    echo "  [2] This project only ($(pwd)/.claude/settings.local.json)"
    read -r -p "Choose [1/2]: " choice || choice="1"
    case "${choice:-1}" in
      2) SCOPE="project" ;;
      *) SCOPE="global" ;;
    esac
  else
    SCOPE="global"
  fi
fi

if [[ "$SCOPE" == "project" ]]; then
  SETTINGS_FILE="$(pwd)/.claude/settings.local.json"
  mkdir -p "$(pwd)/.claude"
else
  SETTINGS_FILE="$HOME/.claude/settings.json"
  mkdir -p "$HOME/.claude"
fi

chmod +x "$HOOK_SCRIPT"

python3 - "$SETTINGS_FILE" "$HOOK_SCRIPT" "$ACTION" <<'PY'
import json, os, shutil, sys, time

settings_path, hook_script, action = sys.argv[1], sys.argv[2], sys.argv[3]
data = {}

if os.path.exists(settings_path):
    with open(settings_path, "r", encoding="utf-8") as f:
        raw = f.read().strip()
    if raw:
        try:
            data = json.loads(raw)
        except json.JSONDecodeError as e:
            print(f"❌ Refusing to modify {settings_path}: invalid JSON ({e}). Fix the file first.", file=sys.stderr)
            sys.exit(1)
    backup_path = f"{settings_path}.bak.{int(time.time())}"
    shutil.copy2(settings_path, backup_path)
    print(f"• Backup saved: {backup_path}")

hooks = data.setdefault("hooks", {})

def is_pilot_entry(entry):
    if not isinstance(entry, dict):
        return False
    return any("claude-hook.sh" in str(h.get("command", "")) or "pilot hook claude" in str(h.get("command", "")) for h in entry.get("hooks", []))

# Always remove old pilot entries first (handles both upgrade and --uninstall cleanly)
for event in ("PreToolUse", "Notification", "Stop"):
    if event in hooks and isinstance(hooks[event], list):
        hooks[event] = [e for e in hooks[event] if not is_pilot_entry(e)]

if action == "--uninstall":
    with open(settings_path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    print(f"✓ Uninstalled Nothing Pilot hooks from {settings_path}")
    sys.exit(0)

event_matchers = {
    "PreToolUse": "Bash|Edit|MultiEdit|Write|NotebookEdit",
    "Notification": "",
    "Stop": "",
}

for event, matcher in event_matchers.items():
    entries = hooks.setdefault(event, [])
    entries.append({
        "matcher": matcher,
        "hooks": [{
            "type": "command",
            "command": f'"{hook_script}" {event}',
            "timeout": 60,
        }]
    })

with open(settings_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")

print(f"✓ Installed Nothing Pilot hooks into {settings_path}")
print("  • Scope: Terminal Claude Code sessions gated; other Claude-based apps are watch-only unless opted in.")
print("  • Matcher: Bash|Edit|MultiEdit|Write|NotebookEdit, timeout: 60s")
PY
