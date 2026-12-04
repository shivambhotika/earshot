#!/usr/bin/env bash
# Nothing Pilot — Authenticated Claude Code Hook Bridge (PreToolUse / Notification / Stop)
# Safety guarantees:
# - Authenticates with per-install 0600 token at ~/Library/Application Support/NothingPilot/agent-token.
# - ONLY prints permissionDecision: "allow" on explicit human approval ("allow").
# - On "passthrough" (Monitor mode / YOLO non-gated), prints NOTHING so Claude's normal permissions still apply!
# - On "deny" (or steering), prints permissionDecision: "deny" with the user's steering reason.
set -euo pipefail

ENDPOINT="${NOTHING_PILOT_URL:-http://127.0.0.1:47321}"
EVENT_KIND="${1:-PreToolUse}"
INPUT_JSON="$(cat)"

python3 - "$ENDPOINT" "$EVENT_KIND" "$INPUT_JSON" <<'PY'
import json, os, sys, urllib.request

endpoint, event_kind, raw = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    data = json.loads(raw) if raw.strip() else {}
except Exception:
    data = {}

token_path = os.path.expanduser("~/Library/Application Support/NothingPilot/agent-token")
if not os.path.exists(token_path):
    sys.exit(0)
with open(token_path, "r", encoding="utf-8") as tf:
    agent_token = tf.read().strip()

session_id = data.get("session_id") or "claude-default"
cwd = data.get("cwd") or os.getcwd()
repo_name = os.path.basename(cwd.rstrip("/")) or "workspace"

def post_json(path, payload, timeout=55):
    req = urllib.request.Request(
        f"{endpoint}{path}",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {agent_token}",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))

try:
    if event_kind == "PreToolUse":
        tool_name = data.get("tool_name") or "Tool"
        if tool_name in ("Read", "Glob", "Grep", "LS", "TodoWrite", "WebSearch", "WebFetch"):
            sys.exit(0)
        tool_input = data.get("tool_input") or {}
        cmd = tool_input.get("command") or tool_input.get("file_path") or json.dumps(tool_input)[:160]
        decision = post_json("/v1/approvals", {
            "sessionID": session_id,
            "agentName": "Claude Code",
            "repoName": repo_name,
            "repoPath": cwd,
            "toolName": tool_name,
            "command": str(cmd),
        }, timeout=55)
        resolution = decision.get("resolution", "passthrough")
        # CRITICAL: Never emit synthetic "allow" on passthrough!
        if resolution == "passthrough":
            sys.exit(0)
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
        summary = "Turn completed"
        transcript_path = data.get("transcript_path") or ""
        if transcript_path and os.path.isfile(transcript_path):
            try:
                last_text = ""
                with open(transcript_path, "r", encoding="utf-8", errors="ignore") as tf:
                    for line in tf:
                        line = line.strip()
                        if not line:
                            continue
                        try:
                            entry = json.loads(line)
                        except Exception:
                            continue
                        msg = entry.get("message") if isinstance(entry.get("message"), dict) else entry
                        role = msg.get("role") or entry.get("type") or ""
                        if role != "assistant":
                            continue
                        content = msg.get("content")
                        if isinstance(content, str) and content.strip():
                            last_text = content.strip()
                        elif isinstance(content, list):
                            texts = [
                                blk.get("text", "").strip()
                                for blk in content
                                if isinstance(blk, dict) and blk.get("type") == "text" and blk.get("text", "").strip()
                            ]
                            if texts:
                                last_text = " ".join(texts)
                if last_text:
                    words = last_text.replace("\n", " ").split()
                    summary = " ".join(words[:12])
                    if len(words) > 12:
                        summary += "..."
            except Exception:
                pass
        post_json("/v1/events", {
            "type": "completed",
            "sessionID": session_id,
            "agentName": "Claude Code",
            "repoName": repo_name,
            "summary": summary,
        }, timeout=3)
    else:
        notif_type = data.get("notification_type") or ""
        msg = data.get("message") or ("Claude is waiting for your input" if notif_type == "idle_prompt" else "Needs attention")
        post_json("/v1/events", {
            "type": "notification",
            "sessionID": session_id,
            "agentName": "Claude Code",
            "repoName": repo_name,
            "summary": msg,
        }, timeout=3)
except Exception:
    # Fail open cleanly without printing synthetic allow
    sys.exit(0)
PY
