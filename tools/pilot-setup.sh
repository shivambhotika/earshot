#!/usr/bin/env bash
# Nothing Pilot — Universal Multi-Harness Auto-Detector & Installer
# Detects and wires Claude Code, OpenAI Codex, Gemini CLI / Antigravity, Cursor, and prints Devin webhook setup.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MCP_SERVER="$SCRIPT_DIR/nothing-pilot-mcp.py"
CLAUDE_INSTALLER="$SCRIPT_DIR/install-claude-hooks.sh"
DRY_RUN="${1:-}"

chmod +x "$MCP_SERVER" "$CLAUDE_INSTALLER" "$SCRIPT_DIR/claude-hook.sh" "$SCRIPT_DIR/np-notify"

echo "────────────────────────────────────────────────────────"
echo "  NOTHING PILOT // UNIVERSAL AGENT HARNESS DISCOVERY"
echo "────────────────────────────────────────────────────────"

# 1. Claude Code
if [ -d "$HOME/.claude" ]; then
  echo "✓ Detected: Claude Code (~/.claude)"
  if [ "$DRY_RUN" != "--dry-run" ]; then
    "$CLAUDE_INSTALLER"
  fi
fi

# 2. Cursor (~/.cursor/mcp.json)
if [ -d "$HOME/.cursor" ]; then
  echo "✓ Detected: Cursor (~/.cursor)"
  if [ "$DRY_RUN" != "--dry-run" ]; then
    python3 - "$HOME/.cursor/mcp.json" "$MCP_SERVER" <<'PY'
import json, os, sys
path, server = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(path):
    try:
        with open(path) as f: data = json.load(f)
    except Exception: data = {}
data.setdefault("mcpServers", {})["nothing-pilot"] = {
    "command": "python3",
    "args": [server]
}
with open(path, "w") as f:
    json.dump(data, f, indent=2); f.write("\n")
print(f"  → Registered nothing-pilot MCP in {path}")
PY
  fi
fi

# 3. Gemini CLI / Antigravity (~/.gemini/settings.json)
if [ -d "$HOME/.gemini" ]; then
  echo "✓ Detected: Gemini / Antigravity (~/.gemini)"
  if [ "$DRY_RUN" != "--dry-run" ]; then
    python3 - "$HOME/.gemini/settings.json" "$MCP_SERVER" <<'PY'
import json, os, sys
path, server = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(path):
    try:
        with open(path) as f: data = json.load(f)
    except Exception: data = {}
data.setdefault("mcpServers", {})["nothing-pilot"] = {
    "command": "python3",
    "args": [server]
}
with open(path, "w") as f:
    json.dump(data, f, indent=2); f.write("\n")
print(f"  → Registered nothing-pilot MCP in {path}")
PY
  fi
fi

# 4. OpenAI Codex (~/.codex/config.toml)
if [ -d "$HOME/.codex" ]; then
  echo "✓ Detected: OpenAI Codex (~/.codex)"
  if [ "$DRY_RUN" != "--dry-run" ]; then
    CONFIG="$HOME/.codex/config.toml"
    touch "$CONFIG"
    if ! grep -q '\[mcp_servers\.nothing_pilot\]' "$CONFIG" 2>/dev/null; then
      cat >> "$CONFIG" <<EOF

[mcp_servers.nothing_pilot]
command = "python3"
args = ["$MCP_SERVER"]
EOF
      echo "  → Registered nothing_pilot MCP in $CONFIG"
    else
      echo "  → nothing_pilot MCP already present in $CONFIG"
    fi
  fi
fi

# 5. Cloud Agents (Devin, GitHub Actions, Custom)
echo "• Cloud Agents (Devin / CI): Deploy relay/worker.js and point webhooks to:"
echo "  POST https://<your-worker>.workers.dev/webhook/devin/<deviceID>"
echo "────────────────────────────────────────────────────────"
