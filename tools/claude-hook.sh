#!/usr/bin/env bash
# Nothing Pilot — Claude Code Hook Shim (delegates to fast native `pilot hook claude`)
set -euo pipefail
PILOT_BIN="${NOTHING_PILOT_BIN:-$HOME/.local/bin/pilot}"
if [ ! -x "$PILOT_BIN" ] && [ -x "/Applications/Nothing Pilot.app/Contents/Resources/bin/pilot" ]; then
  PILOT_BIN="/Applications/Nothing Pilot.app/Contents/Resources/bin/pilot"
fi
if [ -x "$PILOT_BIN" ]; then
  exec "$PILOT_BIN" hook claude "${1:-PreToolUse}"
fi
# If Nothing Pilot isn't installed, exit 0 printing nothing so Claude continues normally
exit 0
