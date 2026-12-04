#!/usr/bin/env bash
# Nothing Pilot — Claude Code Hook Bridge (PreToolUse / Notification / Stop)
# Reads Claude Code hook JSON from stdin and bridges it to Nothing Pilot on 127.0.0.1:47321.
set -euo pipefail

ENDPOINT="${NOTHING_PILOT_URL:-http://127.0.0.1:47321}"
EVENT_KIND="${1:-PreToolUse}"
INPUT_JSON="$(cat)"

python3 - "$ENDPOINT" "$EVENT_KIND" "$INPUT_JSON" <<'PY'
import json, os, sys, urllib.request, urllib.error

endpoint, event_kind, raw = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    data = json.loads(raw) if raw.strip() else {}
except Exception:
    data = {}

session_id = data.get("session_id") or "claude-default"
cwd = data.get("cwd") or os.getcwd()
repo_name = os.path.basename(cwd.rstrip("/")) or "workspace"

def post_json(path, payload, timeout=180):
    req = urllib.request.Request(
        f"{endpoint}{path}",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))

try:
    if event_kind == "PreToolUse":
        tool_name = data.get("tool_name") or "Tool"
        # Never spam approvals for read-only / non-mutating inspection tools
        if tool_name in ("Read", "Glob", "Grep", "LS", "TodoWrite", "WebSearch", "WebFetch"):
            sys.exit(0)
        tool_input = data.get("tool_input") or {}
        cmd = tool_input.get("command") or tool_input.get("file_path") or json.dumps(tool_input)[:120]
        decision = post_json("/v1/approvals", {
            "sessionID": session_id,
            "agentName": "Claude Code",
            "repoName": repo_name,
            "toolName": tool_name,
            "command": str(cmd),
        }, timeout=180)
        resolution = decision.get("resolution", "allow")
        steer = decision.get("steerMessage")
        out = {
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "allow" if resolution == "allow" else "deny",
                "permissionDecisionReason": steer or f"Decided via Nothing Pilot ({decision.get('decidedBy', 'mac')})"
            }
        }
        print(json.dumps(out))
    elif event_kind == "Stop":
        post_json("/v1/events", {
            "type": "completed",
            "sessionID": session_id,
            "agentName": "Claude Code",
            "repoName": repo_name,
            "summary": "Turn completed",
        }, timeout=3)
    else:
        post_json("/v1/events", {
            "type": "notification",
            "sessionID": session_id,
            "agentName": "Claude Code",
            "repoName": repo_name,
            "summary": data.get("message") or "Needs attention",
        }, timeout=3)
except Exception:
    # If Nothing Pilot isn't running, fail open cleanly so Claude Code is never stuck.
    sys.exit(0)
PY
