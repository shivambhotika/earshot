#!/usr/bin/env bash
# Nothing Pilot — One-line macOS installer (no sudo required)
# Usage: curl -fsSL https://nothing-pilot.vercel.app/install | bash
set -euo pipefail

DOMAIN="${NOTHING_PILOT_DOMAIN:-nothing-pilot.vercel.app}"
RELEASE_URL="https://${DOMAIN}/release.json"

# 1. Require macOS 14.0+ (Sonoma or newer)
if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: Nothing Pilot runs on macOS 14 or newer." >&2
  exit 1
fi

MAC_VER="$(sw_vers -productVersion)"
MAC_MAJOR="${MAC_VER%%.*}"
if [ "${MAC_MAJOR:-0}" -lt 14 ]; then
  echo "Error: Nothing Pilot requires macOS 14+ (found macOS ${MAC_VER})." >&2
  exit 1
fi

# 2. Prepare temp workspace and clean it up on exit
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 3. Fetch release.json and parse with macOS built-in plutil (no jq or python needed)
RELEASE_JSON="$TMP_DIR/release.json"
echo "Checking latest Nothing Pilot release..."
curl -fsSL "$RELEASE_URL" -o "$RELEASE_JSON"

json_field() {
  plutil -extract "$1" raw -o - "$RELEASE_JSON" 2>/dev/null || true
}

IS_PUBLIC="$(json_field public)"
VERSION="$(json_field version)"
ZIP_URL="$(json_field macZipUrl)"
EXPECTED_SHA="$(json_field sha256)"

if [ "$IS_PUBLIC" = "false" ] || [ -z "$ZIP_URL" ] || [ -z "$EXPECTED_SHA" ]; then
  echo "Error: Public macOS releases are not published yet. Check https://github.com/shivambhotika/nothing-pilot/releases." >&2
  exit 1
fi

# 4. Download release archive
ZIP_FILE="$TMP_DIR/NothingPilot-${VERSION}-macos.zip"
echo "Downloading Nothing Pilot v${VERSION}..."
curl -fL --progress-bar "$ZIP_URL" -o "$ZIP_FILE"

# 5. Verify SHA-256 checksum before touching Applications
ACTUAL_SHA="$(shasum -a 256 "$ZIP_FILE" | awk '{print $1}')"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
  echo "Error: SHA-256 mismatch!" >&2
  echo "  Expected: $EXPECTED_SHA" >&2
  echo "  Actual:   $ACTUAL_SHA" >&2
  rm -f "$ZIP_FILE"
  exit 1
fi
echo "✓ Verified SHA-256"

# 6. Quit any running instance cleanly
osascript -e 'quit app "Nothing Pilot"' >/dev/null 2>&1 || true
sleep 0.5

# 7. Extract and install to /Applications (or ~/Applications if not writable)
EXTRACT_DIR="$TMP_DIR/extracted"
mkdir -p "$EXTRACT_DIR"
ditto -x -k "$ZIP_FILE" "$EXTRACT_DIR"

SRC_APP="$EXTRACT_DIR/Nothing Pilot.app"
if [ ! -d "$SRC_APP" ]; then
  echo "Error: Nothing Pilot.app not found in archive." >&2
  exit 1
fi

if [ -w "/Applications" ]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi

TARGET_APP="$INSTALL_DIR/Nothing Pilot.app"
rm -rf "$TARGET_APP"
mv "$SRC_APP" "$TARGET_APP"

# 8. Clear the Gatekeeper quarantine attribute so this unsigned/ad-hoc open-source build
#    opens cleanly without the "cannot be verified" modal dialog.
xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true

# 9. Launch Nothing Pilot
open "$TARGET_APP"

echo ""
echo "✓ Nothing Pilot ${VERSION} installed. Look for the icon in your menu bar."
echo "Next: connect your buds, then run Setup from the menu."
