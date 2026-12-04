#!/usr/bin/env bash
# Nothing Pilot — Disk-Safe Local Model Manager (TTS: Kokoro-82M int8, STT: Whisper/Moonshine)
# Auto-discovers existing models on the Mac first to avoid duplicate downloads.
set -euo pipefail

MODEL_ROOT="$HOME/Library/Application Support/NothingPilot/models"
mkdir -p "$MODEL_ROOT/kokoro-82m" "$MODEL_ROOT/whisper"

MODE="${1:-scan}"

free_mb() {
  df -m / | awk 'NR==2 {print $4}'
}

scan_existing() {
  echo "=== Scanning Mac for Existing Local STT/TTS Models ==="
  local found=0
  for path in \
    "$MODEL_ROOT" \
    "$HOME/.cache/huggingface/hub" \
    "$HOME/.cache/whisper" \
    "$HOME/.cache/mlx_audio" \
    "$HOME/Library/Application Support/superwhisper" \
    "/opt/homebrew/share/whisper-cpp"; do
    if [ -d "$path" ]; then
      while IFS= read -r hit; do
        echo "  ✓ Found: $hit"
        found=1
      done < <(find "$path" -maxdepth 4 \( -name "*kokoro*.onnx" -o -name "ggml-*.bin" -o -name "*parakeet*" -o -name "*moonshine*" -o -name "*voices*.bin" \) 2>/dev/null || true)
    fi
  done
  if [ "$found" -eq 0 ]; then
    echo "  • No external STT/TTS weights found yet (using Apple built-in 0 MB Neural TTS & On-Device STT)."
  fi
  echo "  • Free disk space on /: $(free_mb) MB"
}

download_compact() {
  local avail
  avail="$(free_mb)"
  echo "Free space on /: ${avail} MB"
  # Compact profile: Kokoro-82M int8 (~88 MB) + voices (~27 MB) + Whisper base.en q5_1 (~57 MB) = ~172 MB
  if [ "$avail" -lt 700 ]; then
    echo "⚠️  Refusing download: need at least 700 MB free (safety buffer) to download 172 MB compact models."
    exit 1
  fi

  echo "→ Downloading Kokoro-82M int8 (~88 MB, Apache 2.0)..."
  curl -fL --progress-bar \
    "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.int8.onnx" \
    -o "$MODEL_ROOT/kokoro-82m/kokoro-v1.0.int8.onnx"

  echo "→ Downloading Kokoro voices pack (~27 MB)..."
  curl -fL --progress-bar \
    "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin" \
    -o "$MODEL_ROOT/kokoro-82m/voices-v1.0.bin"

  echo "→ Downloading Whisper base.en quantized q5_1 (~57 MB, MIT)..."
  curl -fL --progress-bar \
    "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en-q5_1.bin" \
    -o "$MODEL_ROOT/whisper/ggml-base.en-q5_1.bin"

  echo "✓ Compact local models installed in $MODEL_ROOT"
}

case "$MODE" in
  scan) scan_existing ;;
  compact) download_compact ;;
  *)
    echo "Usage: $0 <scan|compact>"
    exit 1
    ;;
esac
