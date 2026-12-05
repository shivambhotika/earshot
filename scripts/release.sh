#!/usr/bin/env bash
# Nothing Pilot — Local Release Packager (Mac .zip + SHA-256 + Android APK + site/release.json)
# Does NOT publish automatically; prints the exact `gh release create` command at the end.
set -euo pipefail

VERSION="${1:-}"
ALLOW_ADHOC="false"
CHANNEL="stable"
for arg in "$@"; do
  if [ "$arg" = "--allow-adhoc" ]; then ALLOW_ADHOC="true"; fi
  if [ "$arg" = "--beta" ]; then CHANNEL="beta"; fi
done
if [ -z "$VERSION" ] || [ "$VERSION" = "--allow-adhoc" ] || [ "$VERSION" = "--beta" ]; then
  echo "Usage: ./scripts/release.sh <version> [--beta] [--allow-adhoc]   (e.g. ./scripts/release.sh 0.2.4 --beta)" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OWNER="${NP_GITHUB_OWNER:-shivambhotika}"
REPO="${NP_GITHUB_REPO:-nothing-pilot}"
OUT_DIR="$REPO_ROOT/dist/release-${VERSION}"
mkdir -p "$OUT_DIR"

# 0. Require stable Mac signing identity unless --allow-adhoc is passed
if [ -z "${NP_SIGN_IDENTITY:-}" ] && [ "$ALLOW_ADHOC" != "true" ]; then
  echo "ERROR: NP_SIGN_IDENTITY is not set." >&2
  echo "  Ad-hoc signatures force macOS to re-prompt for Bluetooth/Mic/Speech on every update." >&2
  echo "  See docs/RELEASING.md to create a reusable certificate, or pass --allow-adhoc for local test builds." >&2
  exit 1
fi

echo "────────────────────────────────────────────────────────"
echo "  NOTHING PILOT // PACKAGING RELEASE v${VERSION}"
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
      echo "  Set NP_KEYSTORE & NP_KEYSTORE_PASS to the v0.1.0 release keystore so Android updates don't conflict." >&2
      exit 1
    fi
    echo "✓ APK signing cert matches pinned SHA-256"
  fi
fi

APK_OUT="$OUT_DIR/NothingPilot-${VERSION}.apk"
cp "$APK_SRC" "$APK_OUT"

# 2. Build Mac app in release mode
"$REPO_ROOT/macos/NothingPilotApp/scripts/build-app.sh" release
APP_BUNDLE="$REPO_ROOT/macos/NothingPilotApp/dist/Nothing Pilot.app"

# 3. Code sign
if [ -n "${NP_SIGN_IDENTITY:-}" ]; then
  echo "Signing with identity: $NP_SIGN_IDENTITY"
  codesign --force --deep --sign "$NP_SIGN_IDENTITY" "$APP_BUNDLE"
else
  echo "⚠️  WARNING: NP_SIGN_IDENTITY not set — signing ad-hoc (--sign -)." >&2
  echo "   Ad-hoc signatures change each build, so macOS will re-ask for permissions after updates." >&2
  echo "   See docs/RELEASING.md to create a reusable self-signed Code Signing certificate." >&2
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

# 4. Zip with ditto and write SHA-256
ZIP_NAME="NothingPilot-${VERSION}-macos.zip"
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
APK_VC="${APK_VC:-3}"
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
    "Universal Agent Hooks & Native Swift MCP (<5ms) for Claude Code, Cursor, Codex & Gemini CLI + inline code diffs",
    "iPhone Web Push (RFC 8291 aes128gcm) + Tailscale HTTPS + iOS Shortcuts + Two Macs, One Phone switcher",
    "Decluttered Notch Settings screen, 1/N approval switcher, FOCUS SESSION jump, MediaRemote & standard Bluetooth headphone support"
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
echo "  • $ZIP_OUT (${SIZE_MB} MB)"
echo "  • $ZIP_OUT.sha256 ($SHA256)"
echo "  • $APK_OUT"
echo "  • Updated site/${MANIFEST_NAME}"
echo ""
echo "To publish on GitHub (not run automatically):"
echo "  gh release create v${VERSION} \\"
echo "    \"$ZIP_OUT\" \\"
echo "    \"$ZIP_OUT.sha256\" \\"
echo "    \"$APK_OUT\" \\"
echo "    --title \"Nothing Pilot v${VERSION}\" \\"
echo "    --generate-notes"
