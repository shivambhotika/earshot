#!/usr/bin/env bash
# Earshot — Build from Source (requires only macOS 14+ and Xcode Command Line Tools)
# Usage: ./scripts/build-from-source.sh
set -euo pipefail

BRAND_NAME="Earshot"
BRAND_CLI="earshot"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: ${BRAND_NAME} runs on macOS 14 or newer." >&2
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "Error: Swift toolchain not found. Install Xcode Command Line Tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "1/4 Building ${BRAND_NAME}.app and ${BRAND_CLI} CLI from source..."
"$REPO_ROOT/macos/NothingPilotApp/scripts/build-app.sh" release

APP_SRC="$REPO_ROOT/macos/NothingPilotApp/dist/${BRAND_NAME}.app"
if [ ! -d "$APP_SRC" ]; then
  echo "Error: Build did not produce $APP_SRC" >&2
  exit 1
fi

echo "2/4 Signing locally (ad-hoc, inside-out)..."
CLI_BIN="$APP_SRC/Contents/Resources/bin/${BRAND_CLI}"
[ -f "$CLI_BIN" ] && codesign --force --sign - "$CLI_BIN"
codesign --force --sign - "$APP_SRC"
codesign --verify --strict "$APP_SRC"

echo "3/4 Installing to Applications..."
if [ -w "/Applications" ]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi

osascript -e "quit app \"${BRAND_NAME}\"" >/dev/null 2>&1 || true
sleep 0.5

TARGET_APP="$INSTALL_DIR/${BRAND_NAME}.app"
if [ -d "$TARGET_APP" ]; then
  mv "$TARGET_APP" "$HOME/.Trash/${BRAND_NAME}-$(date +%s).app" 2>/dev/null || rm -rf "$TARGET_APP"
fi
ditto "$APP_SRC" "$TARGET_APP"

echo "4/4 Opening ${TARGET_APP}..."
open "$TARGET_APP"
echo "✓ Built and installed ${BRAND_NAME} from source."
