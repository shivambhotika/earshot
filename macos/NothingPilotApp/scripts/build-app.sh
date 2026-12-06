#!/usr/bin/env bash
set -euo pipefail

BRAND_NAME="Earshot"
BRAND_CLI="earshot"
LEGACY_CLI="pilot"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG="${1:-debug}"

cd "$APP_ROOT"
APP_SCRATCH="${NP_SCRATCH_ROOT:+$NP_SCRATCH_ROOT/app}"
if [ -n "$APP_SCRATCH" ]; then
  swift build -c "$CONFIG" --scratch-path "$APP_SCRATCH"
  BIN_PATH="$APP_SCRATCH/$CONFIG/NothingPilotApp"
else
  swift build -c "$CONFIG"
  BIN_PATH="$APP_ROOT/.build/$CONFIG/NothingPilotApp"
fi
APP_BUNDLE="$APP_ROOT/dist/${BRAND_NAME}.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/NothingPilotApp"
cp "$APP_ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$APP_ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$APP_ROOT/Resources/MenuBarIcon.png" "$APP_ROOT/Resources/MenuBarIcon@2x.png" "$APP_BUNDLE/Contents/Resources/"
if [ -f "$APP_ROOT/Resources/release-pubkey.txt" ]; then
  cp "$APP_ROOT/Resources/release-pubkey.txt" "$APP_BUNDLE/Contents/Resources/release-pubkey.txt"
fi

# Web companion assets (including brand.js & sw.js)
if [ -d "$APP_ROOT/../../mobile" ]; then
  MOBILE_SRC="$APP_ROOT/../../mobile"
  MOBILE_DST="$APP_BUNDLE/Contents/Resources/mobile"
  mkdir -p "$MOBILE_DST"
  for f in index.html app.js styles.css manifest.json sw.js brand.js pair-v3.js; do
    [ -f "$MOBILE_SRC/$f" ] && cp "$MOBILE_SRC/$f" "$MOBILE_DST/$f"
  done
  cp -R "$MOBILE_SRC/icons" "$MOBILE_DST/icons"
  if [ -d "$MOBILE_SRC/fonts" ]; then
    cp -R "$MOBILE_SRC/fonts" "$MOBILE_DST/fonts"
  fi
  if [ -d "$MOBILE_SRC/android/dist" ]; then
    mkdir -p "$MOBILE_DST/android/dist"
    for apk in "$MOBILE_SRC"/android/dist/*.apk; do
      [ -f "$apk" ] && cp "$apk" "$MOBILE_DST/android/dist/"
    done
    [ -f "$MOBILE_SRC/android/dist/latest.json" ] && cp "$MOBILE_SRC/android/dist/latest.json" "$MOBILE_DST/android/dist/latest.json"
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

# Build and bundle the standalone `earshot` CLI (+ legacy `pilot` symlink)
if [ -d "$APP_ROOT/../PilotCLI" ]; then
  CLI_SCRATCH="${NP_SCRATCH_ROOT:+$NP_SCRATCH_ROOT/cli}"
  if [ -n "$CLI_SCRATCH" ]; then
    (cd "$APP_ROOT/../PilotCLI" && swift build -c "$CONFIG" --scratch-path "$CLI_SCRATCH")
    CLI_BIN="$CLI_SCRATCH/$CONFIG/pilot"
  else
    (cd "$APP_ROOT/../PilotCLI" && swift build -c "$CONFIG")
    CLI_BIN="$APP_ROOT/../PilotCLI/.build/$CONFIG/pilot"
  fi
  if [ -f "$CLI_BIN" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/bin"
    cp "$CLI_BIN" "$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
    chmod +x "$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
    ln -sf "${BRAND_CLI}" "$APP_BUNDLE/Contents/Resources/bin/${LEGACY_CLI}"
  fi
fi

xattr -cr "$APP_BUNDLE" 2>/dev/null || true

# Sign nested CLI binary first, then app bundle (inside-out, no --deep)
if [ -f "$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}" ]; then
  codesign --force --sign - "$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
fi
codesign --force --sign - "$APP_BUNDLE"

echo "✓ Built: $APP_BUNDLE"
