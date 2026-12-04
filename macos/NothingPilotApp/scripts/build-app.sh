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
  if [ -d "$MOBILE_SRC/fonts" ]; then
    cp -R "$MOBILE_SRC/fonts" "$MOBILE_DST/fonts"
  fi
  if [ -d "$MOBILE_SRC/android/dist" ]; then
    mkdir -p "$MOBILE_DST/android/dist"
    for apk in "$MOBILE_SRC"/android/dist/NothingPilot*.apk; do
      [ -f "$apk" ] && cp "$apk" "$MOBILE_DST/android/dist/"
    done
    if [ -f "$MOBILE_SRC/android/dist/latest.json" ]; then
      cp "$MOBILE_SRC/android/dist/latest.json" "$MOBILE_DST/android/dist/latest.json"
    elif [ -f "$MOBILE_DST/android/dist/NothingPilot.apk" ]; then
      APK_SHA256="$(shasum -a 256 "$MOBILE_DST/android/dist/NothingPilot.apk" | awk '{print $1}')"
      APK_SIZE="$(stat -f%z "$MOBILE_DST/android/dist/NothingPilot.apk")"
      printf '{\n  "version": "1.0.1",\n  "versionCode": 2,\n  "filename": "NothingPilot-1.0.1.apk",\n  "sha256": "%s",\n  "size": %s\n}\n' "$APK_SHA256" "$APK_SIZE" > "$MOBILE_DST/android/dist/latest.json"
    fi
  fi
fi
if [ -f "$APP_ROOT/../../tools/kokoro-speak.py" ]; then
  mkdir -p "$APP_BUNDLE/Contents/Resources/tools"
  cp "$APP_ROOT/../../tools/kokoro-speak.py" "$APP_BUNDLE/Contents/Resources/tools/kokoro-speak.py"
fi
for script in install-claude-hooks.sh claude-hook.sh; do
  if [ -f "$APP_ROOT/../../tools/$script" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/tools"
    cp "$APP_ROOT/../../tools/$script" "$APP_BUNDLE/Contents/Resources/tools/$script"
    chmod +x "$APP_BUNDLE/Contents/Resources/tools/$script"
  fi
done

# Build and bundle the standalone `pilot` CLI at Contents/Resources/bin/pilot
if [ -d "$APP_ROOT/../PilotCLI" ]; then
  (cd "$APP_ROOT/../PilotCLI" && swift build -c "$CONFIG")
  PILOT_BIN="$APP_ROOT/../PilotCLI/.build/$CONFIG/pilot"
  if [ -f "$PILOT_BIN" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/bin"
    cp "$PILOT_BIN" "$APP_BUNDLE/Contents/Resources/bin/pilot"
    chmod +x "$APP_BUNDLE/Contents/Resources/bin/pilot"
  fi
fi

# Strip any Finder/resource-fork xattrs before codesign
xattr -cr "$APP_BUNDLE" 2>/dev/null || true

# Ad-hoc sign so macOS TCC Bluetooth permission sticks cleanly across launches
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✓ Built: $APP_BUNDLE"
