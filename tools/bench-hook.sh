#!/usr/bin/env bash
# Nothing Pilot — Claude Hook Latency Benchmark (200 runs each, prints p50 / p95)
set -euo pipefail

PILOT_BIN="${1:-$HOME/Developer/nothing-pilot/macos/PilotCLI/.build/release/pilot}"
if [ ! -x "$PILOT_BIN" ]; then
  echo "Building release pilot binary..."
  (cd "$HOME/Developer/nothing-pilot/macos/PilotCLI" && swift build -c release)
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Create 1 KB and 50 MB synthetic transcripts
python3 - "$TMP_DIR/small.jsonl" "$TMP_DIR/big50mb.jsonl" <<'PY'
import json, sys
small, big = sys.argv[1], sys.argv[2]
msg = json.dumps({"message": {"role": "assistant", "content": [{"type": "text", "text": "Finished refactoring all unit tests and verified build passes."}]}}) + "\n"
with open(small, "w") as f:
    f.write(msg)
pad_line = json.dumps({"message": {"role": "user", "content": "x" * 1000}}) + "\n"
with open(big, "w") as f:
    for _ in range(50000):
        f.write(pad_line)
    f.write(msg)
PY

python3 - "$PILOT_BIN" "$TMP_DIR/small.jsonl" "$TMP_DIR/big50mb.jsonl" <<'PY'
import json, subprocess, sys, time

pilot, small, big = sys.argv[1], sys.argv[2], sys.argv[3]

def bench(label, event, payload, runs=200):
    data = json.dumps(payload).encode()
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        subprocess.run([pilot, "hook", "claude", event], input=data, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        times.append((time.perf_counter() - t0) * 1000.0)
    times.sort()
    p50 = times[int(len(times) * 0.50)]
    p95 = times[int(len(times) * 0.95)]
    print(f"{label:34s} p50={p50:5.1f}ms   p95={p95:5.1f}ms")

bench("PreToolUse (MONITOR / offline)", "PreToolUse", {"session_id": "b1", "cwd": "/tmp", "tool_name": "Bash", "tool_input": {"command": "ls"}})
bench("Stop (1 KB transcript)", "Stop", {"session_id": "b1", "cwd": "/tmp", "transcript_path": small})
bench("Stop (50 MB transcript)", "Stop", {"session_id": "b1", "cwd": "/tmp", "transcript_path": big})
PY
