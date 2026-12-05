#!/usr/bin/env python3
"""
Nothing Pilot — Universal MCP Server (Zero external dependencies, pure Python stdlib)

Works with EVERY MCP-compatible AI coding harness:
  • Claude Code
  • OpenAI Codex
  • Gemini CLI / Antigravity
  • Cursor / Windsurf / Cline / Zed / Custom Agents

Exposes 4 tools over JSON-RPC 2.0 stdio bridging to Nothing Pilot on 127.0.0.1:47321:
  - pilot_request_approval
  - pilot_announce_done
  - pilot_notify
  - pilot_check_status
"""
import json
import os
import shutil
import sys
import urllib.request

# Fast-path: exec native compiled `pilot mcp` (<5ms startup) when installed!
for _cand in (
    shutil.which("pilot"),
    os.path.expanduser("~/.local/bin/pilot"),
    "/opt/homebrew/bin/pilot",
    "/usr/local/bin/pilot",
    "/Applications/Nothing Pilot.app/Contents/Resources/bin/pilot",
):
    if _cand and os.path.isfile(_cand) and os.access(_cand, os.X_OK):
        os.execv(_cand, [_cand, "mcp"])

ENDPOINT = os.environ.get("NOTHING_PILOT_URL", "http://127.0.0.1:47321")
SERVER_INFO = {"name": "nothing-pilot", "version": "1.0.0"}

TOOLS = [
    {
        "name": "pilot_request_approval",
        "description": "Ask the human developer for approval via Nothing Pilot (Mac Notch, Nothing/CMF Earbuds Tap/Pinch/Voice, or Phone AFK Companion). Blocks until approved, denied, or steered.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "agent_name": {"type": "string", "description": "Harness name (e.g., Codex, Antigravity, Cursor, Claude Code)"},
                "repo_name": {"type": "string", "description": "Repository or workspace name"},
                "tool_name": {"type": "string", "description": "Tool or action type (e.g., Bash, Edit, Deploy)"},
                "command": {"type": "string", "description": "Exact command or action summary to approve"},
                "session_id": {"type": "string", "description": "Optional stable session identifier"},
            },
            "required": ["agent_name", "command"],
        },
    },
    {
        "name": "pilot_announce_done",
        "description": "Notify the developer via Left-ear spatial chime and batched local TTS that an agent task finished.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "agent_name": {"type": "string"},
                "repo_name": {"type": "string"},
                "summary": {"type": "string"},
                "session_id": {"type": "string"},
            },
            "required": ["agent_name", "summary"],
        },
    },
    {
        "name": "pilot_notify",
        "description": "Send a live progress update or error alert to the MacBook Notch and Nothing/CMF earbuds.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "agent_name": {"type": "string"},
                "repo_name": {"type": "string"},
                "message": {"type": "string"},
                "is_error": {"type": "boolean"},
                "session_id": {"type": "string"},
            },
            "required": ["agent_name", "message"],
        },
    },
    {
        "name": "pilot_check_status",
        "description": "Return all currently active agent sessions and pending approvals from Nothing Pilot.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "ask_user",
        "description": "Ask the human developer a multiple-choice question via Nothing Pilot (Mac Notch / Earbuds) and wait for their answer.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "question": {"type": "string", "description": "Short, clear question to ask"},
                "options": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Short answer choices (defaults to Yes / No)",
                },
                "agent_name": {"type": "string"},
                "repo_name": {"type": "string"},
                "timeout_sec": {"type": "number", "description": "Seconds to wait (default 60)"},
            },
            "required": ["question"],
        },
    },
]


def load_agent_token():
    path = os.path.expanduser("~/Library/Application Support/NothingPilot/agent-token")
    if os.path.exists(path):
        with open(path, "r", encoding="utf-8") as f:
            return f.read().strip()
    return ""


def http_json(method: str, path: str, payload=None, timeout: int = 55):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Authorization": f"Bearer {load_agent_token()}"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(
        f"{ENDPOINT}{path}",
        data=data,
        headers=headers,
        method=method,
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def handle_tool_call(name: str, args: dict):
    repo = args.get("repo_name") or os.path.basename(os.getcwd()) or "workspace"
    agent = args.get("agent_name") or "AI Agent"
    session = args.get("session_id") or f"mcp-{agent.lower().replace(' ', '-')}-{repo}"

    if name == "pilot_request_approval":
        res = http_json("POST", "/v1/approvals", {
            "sessionID": session,
            "agentName": agent,
            "repoName": repo,
            "toolName": args.get("tool_name") or "Bash",
            "command": args.get("command") or "",
        }, timeout=180)
        return json.dumps(res, indent=2)

    if name == "pilot_announce_done":
        res = http_json("POST", "/v1/events", {
            "type": "completed",
            "sessionID": session,
            "agentName": agent,
            "repoName": repo,
            "summary": args.get("summary") or "Task completed",
        }, timeout=5)
        return json.dumps(res)

    if name == "pilot_notify":
        res = http_json("POST", "/v1/events", {
            "type": "error" if args.get("is_error") else "notification",
            "sessionID": session,
            "agentName": agent,
            "repoName": repo,
            "summary": args.get("message") or "",
        }, timeout=5)
        return json.dumps(res)

    if name == "pilot_check_status":
        res = http_json("GET", "/v1/state", timeout=5)
        return json.dumps(res, indent=2)

    if name == "ask_user":
        timeout_sec = float(args.get("timeout_sec") or 60)
        created = http_json("POST", "/v1/ask", {
            "question": args.get("question") or "",
            "options": args.get("options") or ["Yes", "No"],
            "agent": agent,
            "repo": repo,
            "timeoutSec": timeout_sec,
        }, timeout=10)
        answer = http_json("GET", f"/v1/ask/{created['id']}/wait", timeout=int(timeout_sec) + 10)
        return json.dumps(answer, indent=2)

    raise ValueError(f"Unknown tool: {name}")


def send(obj: dict):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception:
            continue

        req_id = msg.get("id")
        method = msg.get("method")
        params = msg.get("params") or {}

        if method == "initialize":
            send({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": "2024-11-05",
                    "capabilities": {"tools": {}},
                    "serverInfo": SERVER_INFO,
                },
            })
        elif method == "notifications/initialized":
            continue
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            tool_name = params.get("name", "")
            tool_args = params.get("arguments") or {}
            try:
                text = handle_tool_call(tool_name, tool_args)
                send({
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {"content": [{"type": "text", "text": text}]},
                })
            except Exception as e:
                send({
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "isError": True,
                        "content": [{"type": "text", "text": f"Nothing Pilot bridge error: {e}"}],
                    },
                })
        elif req_id is not None:
            send({
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            })


if __name__ == "__main__":
    main()
