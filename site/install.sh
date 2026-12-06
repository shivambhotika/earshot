#!/usr/bin/env bash
# Earshot — One-line macOS installer (no sudo required)
# Usage: curl -fsSL https://nothing-pilot.vercel.app/install | bash
set -euo pipefail

BRAND_NAME="Earshot"
LEGACY_APP_NAME="Nothing Pilot"
DOMAIN="${EARSHOT_DOMAIN:-${NOTHING_PILOT_DOMAIN:-nothing-pilot.vercel.app}}"
RELEASE_URL="https://${DOMAIN}/release.json"

# 1. Require macOS 14.0+ (Sonoma or newer)
if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: ${BRAND_NAME} runs on macOS 14 or newer." >&2
  exit 1
fi

MAC_VER="$(sw_vers -productVersion)"
MAC_MAJOR="${MAC_VER%%.*}"
if [ "${MAC_MAJOR:-0}" -lt 14 ]; then
  echo "Error: ${BRAND_NAME} requires macOS 14+ (found macOS ${MAC_VER})." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
MOUNT_DIR=""
cleanup() {
  if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" -quiet >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

RELEASE_JSON="$TMP_DIR/release.json"
echo "Checking latest ${BRAND_NAME} release..."
curl -fsSL "$RELEASE_URL" -o "$RELEASE_JSON"

json_field() {
  plutil -extract "$1" raw -o - "$RELEASE_JSON" 2>/dev/null || true
}

IS_PUBLIC="$(json_field public)"
VERSION="$(json_field version)"
DMG_URL="$(json_field macDmgUrl)"
DMG_SHA="$(json_field macDmgSha256)"
ZIP_URL="$(json_field macZipUrl)"
ZIP_SHA="$(json_field sha256)"

if [ "$IS_PUBLIC" = "false" ] || { [ -z "$DMG_URL" ] && [ -z "$ZIP_URL" ]; }; then
  echo "Error: Public macOS releases are not published yet. Check https://github.com/shivambhotika/nothing-pilot/releases." >&2
  exit 1
fi

if [ -w "/Applications" ]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi

# Quit any running instance cleanly
osascript -e "quit app \"${BRAND_NAME}\"" >/dev/null 2>&1 || true
osascript -e "quit app \"${LEGACY_APP_NAME}\"" >/dev/null 2>&1 || true
sleep 0.5

TARGET_APP="$INSTALL_DIR/${BRAND_NAME}.app"
LEGACY_APP="$INSTALL_DIR/${LEGACY_APP_NAME}.app"

if [ -n "$DMG_URL" ] && [ -n "$DMG_SHA" ]; then
  DMG_FILE="$TMP_DIR/${BRAND_NAME}-${VERSION}.dmg"
  echo "Downloading ${BRAND_NAME} v${VERSION}..."
  curl -fL --progress-bar "$DMG_URL" -o "$DMG_FILE"

  ACTUAL_SHA="$(shasum -a 256 "$DMG_FILE" | awk '{print $1}')"
  if [ "$ACTUAL_SHA" != "$DMG_SHA" ]; then
    echo "Error: SHA-256 mismatch!" >&2
    echo "  Expected: $DMG_SHA" >&2
    echo "  Actual:   $ACTUAL_SHA" >&2
    exit 1
  fi
  echo "✓ Verified SHA-256"

  MOUNT_DIR="$TMP_DIR/dmg-mount"
  mkdir -p "$MOUNT_DIR"
  hdiutil attach "$DMG_FILE" -mountpoint "$MOUNT_DIR" -nobrowse -quiet
  SRC_APP="$MOUNT_DIR/${BRAND_NAME}.app"
  if [ ! -d "$SRC_APP" ]; then
    echo "Error: ${BRAND_NAME}.app not found in DMG." >&2
    exit 1
  fi
  rm -rf "$TARGET_APP"
  ditto "$SRC_APP" "$TARGET_APP"
  hdiutil detach "$MOUNT_DIR" -quiet || true
  MOUNT_DIR=""
else
  ZIP_FILE="$TMP_DIR/${BRAND_NAME}-${VERSION}-macos.zip"
  echo "Downloading ${BRAND_NAME} v${VERSION}..."
  curl -fL --progress-bar "$ZIP_URL" -o "$ZIP_FILE"

  ACTUAL_SHA="$(shasum -a 256 "$ZIP_FILE" | awk '{print $1}')"
  if [ "$ACTUAL_SHA" != "$ZIP_SHA" ]; then
    echo "Error: SHA-256 mismatch!" >&2
    exit 1
  fi
  echo "✓ Verified SHA-256"

  EXTRACT_DIR="$TMP_DIR/extracted"
  mkdir -p "$EXTRACT_DIR"
  ditto -x -k "$ZIP_FILE" "$EXTRACT_DIR"
  SRC_APP="$EXTRACT_DIR/${BRAND_NAME}.app"
  [ -d "$SRC_APP" ] || SRC_APP="$EXTRACT_DIR/${LEGACY_APP_NAME}.app"
  rm -rf "$TARGET_APP"
  mv "$SRC_APP" "$TARGET_APP"
fi

# Move legacy Nothing Pilot.app to Trash if upgrading from 0.x
if [ -d "$LEGACY_APP" ]; then
  mv "$LEGACY_APP" "$HOME/.Trash/${LEGACY_APP_NAME}-$(date +%s).app" 2>/dev/null || true
fi

# Verify Gatekeeper notarization with spctl (never strips quarantine with xattr -d)
if ! spctl --assess --type execute --verbose "$TARGET_APP"; then
  echo "Error: Gatekeeper verification failed for $TARGET_APP." >&2
  exit 1
fi
echo "✓ Verified Apple notarization"

open "$TARGET_APP"
echo ""
echo "✓ ${BRAND_NAME} ${VERSION} installed in ${INSTALL_DIR}."
echo "Next: connect your agents in the welcome window."
