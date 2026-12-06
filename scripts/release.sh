#!/usr/bin/env bash
# Earshot — Local Release Packager (Pinned-cert macOS .zip + SHA-256 + Android APK + signed manifest)
# Usage: ./scripts/release.sh <version> [--beta] [--allow-adhoc]
set -euo pipefail

BRAND_NAME="Earshot"
BRAND_CLI="earshot"
ENTITLEMENTS_REL="macos/NothingPilotApp/Resources/Earshot.entitlements"

VERSION="${1:-}"
ALLOW_ADHOC="false"
CHANNEL="stable"
for arg in "$@"; do
  if [ "$arg" = "--allow-adhoc" ]; then ALLOW_ADHOC="true"; fi
  if [ "$arg" = "--beta" ]; then CHANNEL="beta"; fi
done
if [ -z "$VERSION" ] || [ "$VERSION" = "--allow-adhoc" ] || [ "$VERSION" = "--beta" ]; then
  echo "Usage: ./scripts/release.sh <version> [--beta] [--allow-adhoc]" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OWNER="${NP_GITHUB_OWNER:-shivambhotika}"
REPO="${NP_GITHUB_REPO:-nothing-pilot}"
OUT_DIR="$REPO_ROOT/dist/release-${VERSION}"
ENTITLEMENTS="$REPO_ROOT/$ENTITLEMENTS_REL"
PINS_FILE="$SCRIPT_DIR/release-pins.txt"
mkdir -p "$OUT_DIR"

# 0. Refuse ad-hoc unless --allow-adhoc is explicitly passed (local test builds only)
if [ -z "${NP_SIGN_IDENTITY:-}" ] && [ "$ALLOW_ADHOC" != "true" ]; then
  echo "ERROR: NP_SIGN_IDENTITY is not set." >&2
  echo "  Ad-hoc signatures reset macOS permissions and break Keychain access on every update." >&2
  echo "  Use your existing pinned signing certificate (see docs/RELEASING.md), or pass --allow-adhoc for local tests only." >&2
  exit 1
fi

echo "────────────────────────────────────────────────────────"
echo "  ${BRAND_NAME} // PACKAGING RELEASE v${VERSION} (${CHANNEL})"
echo "────────────────────────────────────────────────────────"

# 1. Build Android APK first so it can be bundled into the Mac app too
export PATH="/opt/homebrew/opt/openjdk@17/bin:$PATH"
"$REPO_ROOT/mobile/android/build-apk.sh"
APK_SRC="$(ls -1 "$REPO_ROOT"/mobile/android/dist/NothingPilot-*.apk 2>/dev/null | head -n 1 || echo "$REPO_ROOT/mobile/android/dist/NothingPilot.apk")"

# 1b. Enforce pinned APK signing certificate
if [ -f "$PINS_FILE" ]; then
  EXPECTED_CERT_SHA="$(sed -n 's/^APK_CERT_SHA256=//p' "$PINS_FILE" | head -n 1 | tr -d '[:space:]')"
  if [ -n "$EXPECTED_CERT_SHA" ]; then
    APKSIGNER="$(find "${ANDROID_HOME:-$HOME/Library/Android/sdk}/build-tools" -name apksigner 2>/dev/null | sort -V | tail -n 1)"
    ACTUAL_CERT_SHA="$("$APKSIGNER" verify --print-certs "$APK_SRC" | sed -n 's/.*SHA-256 digest: //p' | head -n 1 | tr -d '[:space:]')"
    if [ "$ACTUAL_CERT_SHA" != "$EXPECTED_CERT_SHA" ]; then
      echo "ERROR: APK signing certificate mismatch!" >&2
      echo "  Pinned: $EXPECTED_CERT_SHA" >&2
      echo "  Actual: $ACTUAL_CERT_SHA" >&2
      exit 1
    fi
    echo "✓ APK signing cert matches pinned SHA-256"
  fi
fi

APK_OUT="$OUT_DIR/NothingPilot-${VERSION}.apk"
cp "$APK_SRC" "$APK_OUT"

# 2. Build Mac app in release mode
"$REPO_ROOT/macos/NothingPilotApp/scripts/build-app.sh" release
APP_BUNDLE="$REPO_ROOT/macos/NothingPilotApp/dist/${BRAND_NAME}.app"
if [ ! -d "$APP_BUNDLE" ]; then
  echo "ERROR: Expected app bundle not found at $APP_BUNDLE" >&2
  exit 1
fi

# 3. Code sign individually, inside-out, NEVER with --deep, then codesign --verify --strict
SIGN_ID="${NP_SIGN_IDENTITY:-}"
MAC_CERT_SHA=""

if [ -n "$SIGN_ID" ]; then
  echo "Signing individually (inside-out) with: $SIGN_ID"
  CLI_BIN="$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
  if [ -f "$CLI_BIN" ]; then
    codesign --force --sign "$SIGN_ID" "$CLI_BIN"
  fi
  while IFS= read -r -d '' nested; do
    if file "$nested" | grep -q "Mach-O"; then
      codesign --force --sign "$SIGN_ID" "$nested"
    fi
  done < <(find "$APP_BUNDLE/Contents/Frameworks" "$APP_BUNDLE/Contents/PlugIns" "$APP_BUNDLE/Contents/Helpers" -type f -print0 2>/dev/null || true)

  codesign --force --entitlements "$ENTITLEMENTS" --sign "$SIGN_ID" "$APP_BUNDLE"
  codesign --verify --strict --verbose=2 "$APP_BUNDLE"

  # Extract leaf certificate SHA-256 and enforce scripts/release-pins.txt
  CERT_TMP="$(mktemp -d)"
  (cd "$CERT_TMP" && codesign -dv --extract-certificates "$APP_BUNDLE" >/dev/null 2>&1 || true)
  if [ -f "$CERT_TMP/codesign0" ]; then
    MAC_CERT_SHA="$(openssl x509 -inform DER -in "$CERT_TMP/codesign0" -noout -fingerprint -sha256 | sed 's/.*=//; s/://g' | tr '[:upper:]' '[:lower:]')"
  fi
  rm -rf "$CERT_TMP"

  EXPECTED_MAC_SHA="$(sed -n 's/^MAC_CERT_SHA256=//p' "$PINS_FILE" 2>/dev/null | head -n 1 | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  if [ -n "$EXPECTED_MAC_SHA" ] && [ "$MAC_CERT_SHA" != "$EXPECTED_MAC_SHA" ]; then
    echo "ERROR: Mac signing certificate SHA-256 mismatch!" >&2
    echo "  Pinned: $EXPECTED_MAC_SHA" >&2
    echo "  Actual: ${MAC_CERT_SHA:-none}" >&2
    echo "  Never switch signing certificates — that resets macOS permissions and breaks Keychain access." >&2
    exit 1
  fi
  echo "✓ Mac signing cert verified & matches pin (${MAC_CERT_SHA})"
else
  echo "⚠️  WARNING: --allow-adhoc local test build — signing ad-hoc (--sign -)." >&2
  CLI_BIN="$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
  [ -f "$CLI_BIN" ] && codesign --force --sign - "$CLI_BIN"
  codesign --force --sign - "$APP_BUNDLE"
  codesign --verify --strict "$APP_BUNDLE"
fi

# 4. Zip as Earshot-<version>.zip with ditto and write SHA-256
ZIP_NAME="${BRAND_NAME}-${VERSION}.zip"
ZIP_OUT="$OUT_DIR/$ZIP_NAME"
rm -f "$ZIP_OUT" "$ZIP_OUT.sha256"
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_OUT"

SHA256="$(shasum -a 256 "$ZIP_OUT" | awk '{print $1}')"
echo "$SHA256  $ZIP_NAME" > "$ZIP_OUT.sha256"

SIZE_BYTES="$(stat -f%z "$ZIP_OUT")"
SIZE_MB="$(awk -v b="$SIZE_BYTES" 'BEGIN { printf "%.1f", b / (1024 * 1024) }')"
TODAY="$(date +%Y-%m-%d)"

APK_SHA256="$(shasum -a 256 "$APK_OUT" | awk '{print $1}')"
APK_VC="$(sed -n 's/.*android:versionCode="\([^"]*\)".*/\1/p' "$REPO_ROOT/mobile/android/AndroidManifest.xml" | head -n 1)"
APK_VC="${APK_VC:-9}"
ANCHOR="v${VERSION//./-}"

# 5. Update site/release.json OR site/release-beta.json (S9: NEVER put beta in /release.json!)
MANIFEST_NAME="release.json"
if [ "$CHANNEL" = "beta" ]; then
  MANIFEST_NAME="release-beta.json"
fi
MANIFEST_PATH="$REPO_ROOT/site/${MANIFEST_NAME}"
PUBLISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

cat > "$MANIFEST_PATH" <<EOF
{
  "schema": 2,
  "channel": "${CHANNEL}",
  "publishedAt": "${PUBLISHED_AT}",
  "version": "${VERSION}",
  "date": "${TODAY}",
  "public": true,
  "minMacOS": "14.0",
  "macCertSha256": "${MAC_CERT_SHA}",
  "macZipUrl": "https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}/${ZIP_NAME}",
  "sha256": "${SHA256}",
  "sizeMB": ${SIZE_MB},
  "apkUrl": "https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}/NothingPilot-${VERSION}.apk",
  "apk": {
    "versionName": "${VERSION}",
    "versionCode": ${APK_VC},
    "sha256": "${APK_SHA256}"
  },
  "notes": [
    "Nothing Pilot is now Earshot — walk away from your desk while your AI agents keep working.",
    "One-time 2-minute pairing QR with X25519 ephemeral claim, Mac Keychain secret storage, and screen-capture hiding.",
    "Works with any Bluetooth headphones, 3-step under-2-minute first run, Basic/Advanced Settings, earshot doctor & earshot uninstall."
  ],
  "changelogUrl": "https://nothing-pilot.vercel.app/changelog#${ANCHOR}"
}
EOF

# 5b. Sign manifest with Ed25519 if private key exists
if [ -f "${NP_RELEASE_KEY:-$HOME/.config/nothing-pilot/release-ed25519.key}" ]; then
  "$SCRIPT_DIR/release-key.sh" --sign "$MANIFEST_PATH"
else
  echo "⚠️  NOTE: Ed25519 release key not found — run ./scripts/release-key.sh --init to sign ${MANIFEST_NAME}.sig." >&2
fi

echo ""
echo "✓ Artifacts ready in $OUT_DIR (channel: $CHANNEL)"
echo "  • $ZIP_OUT (${SIZE_MB} MB, SHA-256: $SHA256)"
echo "  • $APK_OUT"
echo "  • Updated site/${MANIFEST_NAME}"
