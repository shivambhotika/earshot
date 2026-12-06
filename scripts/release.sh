#!/usr/bin/env bash
# Earshot — Local Release Packager (Signed & Notarized DMG + Updater ZIP + Android APK + signed manifest)
# Usage: ./scripts/release.sh <version> [--beta] [--allow-adhoc] [--skip-notarize]
set -euo pipefail

BRAND_NAME="Earshot"
BRAND_CLI="earshot"
ENTITLEMENTS_REL="macos/NothingPilotApp/Resources/Earshot.entitlements"
NOTARY_PROFILE="${NP_NOTARY_PROFILE:-earshot-notary}"

VERSION="${1:-}"
ALLOW_ADHOC="false"
SKIP_NOTARIZE="false"
CHANNEL="stable"
for arg in "$@"; do
  if [ "$arg" = "--allow-adhoc" ]; then ALLOW_ADHOC="true"; fi
  if [ "$arg" = "--skip-notarize" ]; then SKIP_NOTARIZE="true"; fi
  if [ "$arg" = "--beta" ]; then CHANNEL="beta"; fi
done
if [ -z "$VERSION" ] || [ "$VERSION" = "--allow-adhoc" ] || [ "$VERSION" = "--beta" ] || [ "$VERSION" = "--skip-notarize" ]; then
  echo "Usage: ./scripts/release.sh <version> [--beta] [--allow-adhoc] [--skip-notarize]" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OWNER="${NP_GITHUB_OWNER:-shivambhotika}"
REPO="${NP_GITHUB_REPO:-nothing-pilot}"
OUT_DIR="$REPO_ROOT/dist/release-${VERSION}"
ENTITLEMENTS="$REPO_ROOT/$ENTITLEMENTS_REL"
mkdir -p "$OUT_DIR"

# 0. Require stable Mac signing identity unless --allow-adhoc is passed
if [ -z "${NP_SIGN_IDENTITY:-}" ] && [ "$ALLOW_ADHOC" != "true" ]; then
  echo "ERROR: NP_SIGN_IDENTITY is not set." >&2
  echo "  Set NP_SIGN_IDENTITY=\"Developer ID Application: ...\" for release builds," >&2
  echo "  or pass --allow-adhoc for local/beta test builds. See docs/RELEASING.md." >&2
  exit 1
fi

echo "────────────────────────────────────────────────────────"
echo "  ${BRAND_NAME} // PACKAGING RELEASE v${VERSION} (${CHANNEL})"
echo "────────────────────────────────────────────────────────"

# 1. Build Android APK first so it can be bundled into the Mac app too
export PATH="/opt/homebrew/opt/openjdk@17/bin:$PATH"
"$REPO_ROOT/mobile/android/build-apk.sh"
APK_SRC="$(ls -1 "$REPO_ROOT"/mobile/android/dist/NothingPilot-*.apk 2>/dev/null | head -n 1 || echo "$REPO_ROOT/mobile/android/dist/NothingPilot.apk")"

# 1b. Enforce pinned APK signing certificate (guarantees in-place Android upgrades from v0.1.0)
PINS_FILE="$SCRIPT_DIR/release-pins.txt"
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

# 3. Code sign individually, inside-out, NEVER with --deep
IS_DEVELOPER_ID="false"
NOTARIZED="false"
TEAM_ID=""
SIGN_ID="${NP_SIGN_IDENTITY:-}"

if [ -n "$SIGN_ID" ]; then
  echo "Signing individually (inside-out) with: $SIGN_ID"
  SIGN_ARGS=(--force --options runtime --timestamp --sign "$SIGN_ID")
  if [[ "$SIGN_ID" == Developer\ ID\ Application:* ]]; then
    IS_DEVELOPER_ID="true"
  fi
  # Sign nested CLI & any Mach-O helpers individually first
  CLI_BIN="$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
  if [ -f "$CLI_BIN" ]; then
    codesign "${SIGN_ARGS[@]}" "$CLI_BIN"
  fi
  while IFS= read -r -d '' nested; do
    if file "$nested" | grep -q "Mach-O"; then
      codesign "${SIGN_ARGS[@]}" "$nested"
    fi
  done < <(find "$APP_BUNDLE/Contents/Frameworks" "$APP_BUNDLE/Contents/PlugIns" "$APP_BUNDLE/Contents/Helpers" -type f -print0 2>/dev/null || true)

  # Sign main app bundle with hardened runtime + entitlements
  codesign "${SIGN_ARGS[@]}" --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
  codesign --verify --strict --verbose=2 "$APP_BUNDLE"
  TEAM_ID="$(codesign -dv --verbose=4 "$APP_BUNDLE" 2>&1 | sed -n 's/^TeamIdentifier=//p' | head -n 1 || true)"
  if [ "$TEAM_ID" = "not set" ]; then TEAM_ID=""; fi
  echo "✓ Verified signature (TeamIdentifier=${TEAM_ID:-none})"
else
  echo "⚠️  WARNING: NP_SIGN_IDENTITY not set — signing ad-hoc (--sign -)." >&2
  CLI_BIN="$APP_BUNDLE/Contents/Resources/bin/${BRAND_CLI}"
  [ -f "$CLI_BIN" ] && codesign --force --sign - "$CLI_BIN"
  codesign --force --sign - "$APP_BUNDLE"
fi

# 4. Build DMG with /Applications alias
DMG_NAME="${BRAND_NAME}-${VERSION}.dmg"
DMG_OUT="$OUT_DIR/$DMG_NAME"
DMG_STAGE="$(mktemp -d)"
trap 'rm -rf "$DMG_STAGE"' EXIT
cp -R "$APP_BUNDLE" "$DMG_STAGE/${BRAND_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"
rm -f "$DMG_OUT" "$DMG_OUT.sha256"
hdiutil create -volname "${BRAND_NAME}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
if [ -n "$SIGN_ID" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG_OUT"
fi

# 4b. Notarize & staple DMG + App when using Developer ID (unless --skip-notarize)
if [ "$IS_DEVELOPER_ID" = "true" ] && [ "$SKIP_NOTARIZE" != "true" ]; then
  echo "Submitting $DMG_NAME to Apple notarization (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$DMG_OUT" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_OUT"
  # Also notarize & staple the app bundle itself so the updater .zip is stapled
  TMP_NOTARY_ZIP="$DMG_STAGE/${BRAND_NAME}-notary.zip"
  ditto -c -k --keepParent "$APP_BUNDLE" "$TMP_NOTARY_ZIP"
  xcrun notarytool submit "$TMP_NOTARY_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP_BUNDLE"
  spctl --assess --type execute --verbose=4 "$APP_BUNDLE"
  NOTARIZED="true"
  echo "✓ Notarized and stapled $DMG_NAME and ${BRAND_NAME}.app"
elif [ "$CHANNEL" = "stable" ] && [ "$ALLOW_ADHOC" != "true" ]; then
  echo "ERROR: Stable releases must be signed with Developer ID Application and notarized." >&2
  exit 1
fi

DMG_SHA256="$(shasum -a 256 "$DMG_OUT" | awk '{print $1}')"
echo "$DMG_SHA256  $DMG_NAME" > "$DMG_OUT.sha256"

# 5. Zip with ditto for the in-app OTA updater and write SHA-256
ZIP_NAME="${BRAND_NAME}-${VERSION}-macos.zip"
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

# 6. Update site/release.json OR site/release-beta.json (S9: NEVER put beta in /release.json!)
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
  "notarized": ${NOTARIZED},
  "teamId": "${TEAM_ID}",
  "signingTransition": "developer-id",
  "macDmgUrl": "https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}/${DMG_NAME}",
  "macDmgSha256": "${DMG_SHA256}",
  "macZipUrl": "https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}/${ZIP_NAME}",
  "sha256": "${SHA256}",
  "sizeMB": ${SIZE_MB},
  "apkUrl": "https://github.com/${OWNER}/${REPO}/releases/download/v${VERSION}/NothingPilot-${VERSION}.apk",
  "apk": {
    "versionName": "${VERSION}",
    "versionCode": ${APK_VC},
    "sha256": "${APK_SHA256}"
  },
  "homebrewTap": $([ "$CHANNEL" = "stable" ] && echo "true" || echo "false"),
  "notes": [
    "Nothing Pilot is now Earshot — walk away from your desk while your AI agents keep working.",
    "One-time 2-minute pairing QR with X25519 ephemeral claim, Mac Keychain secret storage, and screen-capture hiding.",
    "Works with any Bluetooth headphones, 3-step under-2-minute first run, Basic/Advanced Settings, earshot doctor & earshot uninstall."
  ],
  "changelogUrl": "https://nothing-pilot.vercel.app/changelog#${ANCHOR}"
}
EOF

# 6b. Sign manifest with Ed25519 if private key exists
if [ -f "${NP_RELEASE_KEY:-$HOME/.config/nothing-pilot/release-ed25519.key}" ]; then
  "$SCRIPT_DIR/release-key.sh" --sign "$MANIFEST_PATH"
else
  echo "⚠️  NOTE: Ed25519 release key not found — run ./scripts/release-key.sh --init to sign ${MANIFEST_NAME}.sig." >&2
fi

echo ""
echo "✓ Artifacts ready in $OUT_DIR (channel: $CHANNEL, notarized: $NOTARIZED)"
echo "  • $DMG_OUT (SHA-256: $DMG_SHA256)"
echo "  • $ZIP_OUT (${SIZE_MB} MB, SHA-256: $SHA256)"
echo "  • $APK_OUT"
echo "  • Updated site/${MANIFEST_NAME}"
