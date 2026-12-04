#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG="${1:-debug}"

cd "$APP_ROOT"
swift build -c "$CONFIG"

BIN_PATH="$APP_ROOT/.build/$CONFIG/NothingPilotApp"
APP_BUNDLE="$APP_ROOT/dist/Nothing Pilot.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/NothingPilotApp"
cp "$APP_ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -d "$APP_ROOT/../../mobile" ]; then
  cp -R "$APP_ROOT/../../mobile" "$APP_BUNDLE/Contents/Resources/mobile"
fi
if [ -f "$APP_ROOT/../../tools/kokoro-speak.py" ]; then
  mkdir -p "$APP_BUNDLE/Contents/Resources/tools"
  cp "$APP_ROOT/../../tools/kokoro-speak.py" "$APP_BUNDLE/Contents/Resources/tools/kokoro-speak.py"
fi

# Ad-hoc sign so macOS TCC Bluetooth permission sticks cleanly across launches
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✓ Built: $APP_BUNDLE"
