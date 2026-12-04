#!/usr/bin/env bash
# Safely installs Nothing Pilot hooks into ~/.claude/settings.json
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK_SCRIPT="$SCRIPT_DIR/claude-hook.sh"
SETTINGS_FILE="$HOME/.claude/settings.json"

chmod +x "$HOOK_SCRIPT"
mkdir -p "$HOME/.claude"

python3 - "$SETTINGS_FILE" "$HOOK_SCRIPT" <<'PY'
import json, os, sys

settings_path, hook_script = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(settings_path):
    with open(settings_path, "r", encoding="utf-8") as f:
        try:
            data = json.load(f)
        except Exception:
            data = {}

hooks = data.setdefault("hooks", {})
for event in ("PreToolUse", "Notification", "Stop"):
    entries = hooks.setdefault(event, [])
    cmd = f'"{hook_script}" {event}'
    already = any(
        any(h.get("command") == cmd for h in e.get("hooks", []))
        for e in entries if isinstance(e, dict)
    )
    if not already:
        entries.append({
            "matcher": "",
            "hooks": [{"type": "command", "command": cmd}]
        })

with open(settings_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")

print(f"✓ Installed Nothing Pilot hooks into {settings_path}")
PY
