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
# App icon (Finder, Settings, permission prompts) + menu bar template icon
cp "$APP_ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$APP_ROOT/Resources/MenuBarIcon.png" "$APP_ROOT/Resources/MenuBarIcon@2x.png" "$APP_BUNDLE/Contents/Resources/"
# Web companion: only what the phone needs (not the Android/iOS sources or build output)
if [ -d "$APP_ROOT/../../mobile" ]; then
  MOBILE_SRC="$APP_ROOT/../../mobile"
  MOBILE_DST="$APP_BUNDLE/Contents/Resources/mobile"
  mkdir -p "$MOBILE_DST"
  cp "$MOBILE_SRC"/index.html "$MOBILE_SRC"/app.js "$MOBILE_SRC"/styles.css "$MOBILE_SRC"/manifest.json "$MOBILE_DST/"
  cp -R "$MOBILE_SRC/icons" "$MOBILE_DST/icons"
  if [ -f "$MOBILE_SRC/android/dist/NothingPilot.apk" ]; then
    mkdir -p "$MOBILE_DST/android/dist"
    cp "$MOBILE_SRC/android/dist/NothingPilot.apk" "$MOBILE_DST/android/dist/NothingPilot.apk"
  fi
fi
if [ -f "$APP_ROOT/../../tools/kokoro-speak.py" ]; then
  mkdir -p "$APP_BUNDLE/Contents/Resources/tools"
  cp "$APP_ROOT/../../tools/kokoro-speak.py" "$APP_BUNDLE/Contents/Resources/tools/kokoro-speak.py"
fi

# Ad-hoc sign so macOS TCC Bluetooth permission sticks cleanly across launches
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✓ Built: $APP_BUNDLE"
