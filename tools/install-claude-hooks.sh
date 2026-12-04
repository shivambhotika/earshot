#!/usr/bin/env bash
# Safely installs or uninstalls Nothing Pilot hooks in ~/.claude/settings.json
# Safety guarantees:
# - Creates a timestamped backup before every modification.
# - Refuses to overwrite if settings.json contains invalid JSON (never wipes to {}).
# - Uses targeted matcher "Bash|Edit|Write" (does not intercept MCP, Task, or AskUserQuestion).
# - Supports `--uninstall` for clean removal.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK_SCRIPT="$SCRIPT_DIR/claude-hook.sh"
SETTINGS_FILE="$HOME/.claude/settings.json"
ACTION="${1:-install}"

chmod +x "$HOOK_SCRIPT"
mkdir -p "$HOME/.claude"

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
    return any("claude-hook.sh" in str(h.get("command", "")) for h in entry.get("hooks", []))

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

print(f"✓ Installed Nothing Pilot hooks into {settings_path} (matcher: Bash|Edit|MultiEdit|Write|NotebookEdit, timeout: 60s)")
PY
