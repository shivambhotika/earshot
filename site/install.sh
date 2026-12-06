#!/usr/bin/env bash
# Earshot — One-command macOS installer (no sudo required)
# Read this script first: https://nothing-pilot.vercel.app/install.sh
# Usage: curl -fsSL https://nothing-pilot.vercel.app/install.sh | bash
set -euo pipefail

BRAND_NAME="Earshot"
LEGACY_APP_NAME="Nothing Pilot"
DOMAIN="${EARSHOT_DOMAIN:-${NOTHING_PILOT_DOMAIN:-nothing-pilot.vercel.app}}"
RELEASE_URL="https://${DOMAIN}/release.json"
PINNED_MAC_CERT_SHA256="4da8c01d8f0eb78a4248c09bf732f9a8a3813d6a4c45b4ad980cf5350951070b"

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
trap 'rm -rf "$TMP_DIR"' EXIT

echo "1/6 Checking latest ${BRAND_NAME} release..."
RELEASE_JSON="$TMP_DIR/release.json"
curl -fsSL "$RELEASE_URL" -o "$RELEASE_JSON"

json_field() {
  plutil -extract "$1" raw -o - "$RELEASE_JSON" 2>/dev/null || true
}

IS_PUBLIC="$(json_field public)"
VERSION="$(json_field version)"
ZIP_URL="$(json_field macZipUrl)"
EXPECTED_SHA="$(json_field sha256)"

if [ "$IS_PUBLIC" = "false" ] || [ -z "$ZIP_URL" ] || [ -z "$EXPECTED_SHA" ]; then
  echo "Error: Public macOS releases are not published yet." >&2
  exit 1
fi

echo "2/6 Downloading ${BRAND_NAME} v${VERSION}..."
ZIP_FILE="$TMP_DIR/${BRAND_NAME}-${VERSION}.zip"
curl -fL --progress-bar "$ZIP_URL" -o "$ZIP_FILE"

echo "3/6 Verifying SHA-256 checksum..."
ACTUAL_SHA="$(shasum -a 256 "$ZIP_FILE" | awk '{print $1}')"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
  echo "Error: SHA-256 mismatch!" >&2
  echo "  Expected: $EXPECTED_SHA" >&2
  echo "  Actual:   $ACTUAL_SHA" >&2
  exit 1
fi
echo "    ✓ SHA-256 matches"

echo "4/6 Unzipping and verifying signing certificate fingerprint..."
EXTRACT_DIR="$TMP_DIR/extracted"
mkdir -p "$EXTRACT_DIR"
ditto -x -k "$ZIP_FILE" "$EXTRACT_DIR"

SRC_APP="$EXTRACT_DIR/${BRAND_NAME}.app"
[ -d "$SRC_APP" ] || SRC_APP="$EXTRACT_DIR/${LEGACY_APP_NAME}.app"
if [ ! -d "$SRC_APP" ]; then
  echo "Error: ${BRAND_NAME}.app not found in zip." >&2
  exit 1
fi

CERT_DIR="$TMP_DIR/cert"
mkdir -p "$CERT_DIR"
(cd "$CERT_DIR" && codesign -dv --extract-certificates "$SRC_APP" >/dev/null 2>&1 || true)
ACTUAL_CERT_SHA=""
if [ -f "$CERT_DIR/codesign0" ]; then
  ACTUAL_CERT_SHA="$(openssl x509 -inform DER -in "$CERT_DIR/codesign0" -noout -fingerprint -sha256 | sed 's/.*=//; s/://g' | tr '[:upper:]' '[:lower:]')"
fi
if [ "$ACTUAL_CERT_SHA" != "$PINNED_MAC_CERT_SHA256" ]; then
  echo "Error: Certificate fingerprint does not match the pinned ${BRAND_NAME} signing certificate!" >&2
  echo "  Expected: $PINNED_MAC_CERT_SHA256" >&2
  echo "  Actual:   ${ACTUAL_CERT_SHA:-none}" >&2
  echo "  Aborting without installing." >&2
  exit 1
fi
echo "    ✓ Certificate fingerprint matches pin (${ACTUAL_CERT_SHA})"

echo "5/6 Installing to Applications (moving any previous version to Trash)..."
osascript -e "quit app \"${BRAND_NAME}\"" >/dev/null 2>&1 || true
osascript -e "quit app \"${LEGACY_APP_NAME}\"" >/dev/null 2>&1 || true
sleep 0.5

if [ -w "/Applications" ]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi

TARGET_APP="$INSTALL_DIR/${BRAND_NAME}.app"
LEGACY_APP="$INSTALL_DIR/${LEGACY_APP_NAME}.app"
TS="$(date +%s)"
if [ -d "$TARGET_APP" ]; then
  mv "$TARGET_APP" "$HOME/.Trash/${BRAND_NAME}-${TS}.app" 2>/dev/null || rm -rf "$TARGET_APP"
fi
if [ -d "$LEGACY_APP" ]; then
  mv "$LEGACY_APP" "$HOME/.Trash/${LEGACY_APP_NAME}-${TS}.app" 2>/dev/null || true
fi
mv "$SRC_APP" "$TARGET_APP"

# Remove quarantine from Earshot.app only (Earshot is a free open-source project and is not Apple-notarized)
xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true

echo "6/6 Opening ${BRAND_NAME}..."
open "$TARGET_APP"

echo ""
echo "✓ ${BRAND_NAME} ${VERSION} installed in ${TARGET_APP}."
