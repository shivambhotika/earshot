#!/usr/bin/env bash
# Builds a real, signed, installable NothingPilot APK directly with Android SDK 35 (zero Gradle bloat).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BUILD_TOOLS="$SDK/build-tools/35.0.0"
PLATFORM="$SDK/platforms/android-35/android.jar"

MANIFEST="$SCRIPT_DIR/AndroidManifest.xml"
VERSION_NAME="$(sed -n 's/.*android:versionName="\([^"]*\)".*/\1/p' "$MANIFEST" | head -n 1)"
VERSION_CODE="$(sed -n 's/.*android:versionCode="\([^"]*\)".*/\1/p' "$MANIFEST" | head -n 1)"
VERSION_NAME="${VERSION_NAME:-1.0.1}"
VERSION_CODE="${VERSION_CODE:-2}"

BUILD_DIR="$SCRIPT_DIR/build"
DIST_DIR="$SCRIPT_DIR/dist"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/classes" "$BUILD_DIR/dex" "$BUILD_DIR/gen" "$DIST_DIR"

# 1. Compile resources (icons, widget layout, QS tile vector) and generate R.java
"$BUILD_TOOLS/aapt2" compile --dir "$SCRIPT_DIR/res" -o "$BUILD_DIR/res.zip"
"$BUILD_TOOLS/aapt2" link \
  -o "$BUILD_DIR/unaligned.apk" \
  -I "$PLATFORM" \
  --manifest "$MANIFEST" \
  --java "$BUILD_DIR/gen" \
  "$BUILD_DIR/res.zip" \
  --min-sdk-version 26 \
  --target-sdk-version 35

# 2. Compile all Java sources + generated R.java -> bytecode (Java 11 target for d8 compatibility)
CLASSPATH="$PLATFORM"
EXTRA_JARS=()
if [ -d "$SCRIPT_DIR/libs" ]; then
  for jar in "$SCRIPT_DIR"/libs/*.jar; do
    if [ -f "$jar" ]; then
      CLASSPATH="$CLASSPATH:$jar"
      EXTRA_JARS+=("$jar")
    fi
  done
fi

javac -source 11 -target 11 \
  -classpath "$CLASSPATH" \
  -d "$BUILD_DIR/classes" \
  "$BUILD_DIR"/gen/com/nothingpilot/mobile/R.java \
  "$SCRIPT_DIR"/src/com/nothingpilot/mobile/*.java

# 3. Convert bytecode -> Android DEX (space-safe paths!)
if [ "${#EXTRA_JARS[@]}" -gt 0 ]; then
  (cd "$BUILD_DIR/classes" && "$BUILD_TOOLS/d8" --lib "$PLATFORM" --output "$BUILD_DIR/dex" com/nothingpilot/mobile/*.class "${EXTRA_JARS[@]}")
else
  (cd "$BUILD_DIR/classes" && "$BUILD_TOOLS/d8" --lib "$PLATFORM" --output "$BUILD_DIR/dex" com/nothingpilot/mobile/*.class)
fi

# 4. Inject classes.dex into APK
(cd "$BUILD_DIR/dex" && zip -q -u "$BUILD_DIR/unaligned.apk" classes.dex)

# 5. Align APK
"$BUILD_TOOLS/zipalign" -f 4 "$BUILD_DIR/unaligned.apk" "$BUILD_DIR/aligned.apk"

# 6. Sign with release keystore from NP_KEYSTORE / NP_KEYSTORE_PASS, or fall back to debug keystore with a loud warning
if [ -n "${NP_KEYSTORE:-}" ] && [ -f "${NP_KEYSTORE}" ]; then
  KEYSTORE="$NP_KEYSTORE"
  KS_PASS="${NP_KEYSTORE_PASS:-}"
  if [ -z "$KS_PASS" ]; then
    echo "ERROR: NP_KEYSTORE is set but NP_KEYSTORE_PASS is empty." >&2
    exit 1
  fi
  SIGN_ARGS=(--ks "$KEYSTORE" --ks-pass "pass:$KS_PASS")
  if [ -n "${NP_KEY_ALIAS:-}" ]; then
    SIGN_ARGS+=(--ks-key-alias "$NP_KEY_ALIAS")
  fi
  if [ -n "${NP_KEY_PASS:-}" ]; then
    SIGN_ARGS+=(--key-pass "pass:$NP_KEY_PASS")
  fi
else
  echo "⚠️  WARNING: NP_KEYSTORE not set — signing with debug keystore ($HOME/.android/debug.keystore)." >&2
  echo "   Set NP_KEYSTORE and NP_KEYSTORE_PASS for a stable release signature across updates." >&2
  KEYSTORE="$HOME/.android/debug.keystore"
  mkdir -p "$HOME/.android"
  if [ ! -f "$KEYSTORE" ]; then
    keytool -genkey -v -keystore "$KEYSTORE" -storepass android \
      -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 \
      -validity 10000 -dname "CN=NothingPilot,O=Android,C=US" >/dev/null 2>&1
  fi
  SIGN_ARGS=(--ks "$KEYSTORE" --ks-pass pass:android --key-pass pass:android)
fi

rm -f "$DIST_DIR"/Earshot-*.apk "$DIST_DIR"/NothingPilot-*.apk
VERSIONED_APK="$DIST_DIR/Earshot-${VERSION_NAME}.apk"
LEGACY_APK="$DIST_DIR/Earshot.apk"

"$BUILD_TOOLS/apksigner" sign \
  "${SIGN_ARGS[@]}" \
  --out "$VERSIONED_APK" \
  "$BUILD_DIR/aligned.apk"

"$BUILD_TOOLS/apksigner" verify "$VERSIONED_APK"
cp "$VERSIONED_APK" "$LEGACY_APK"

APK_SHA256="$(shasum -a 256 "$VERSIONED_APK" | awk '{print $1}')"
APK_SIZE="$(stat -f%z "$VERSIONED_APK")"

cat > "$DIST_DIR/latest.json" <<EOF
{
  "version": "${VERSION_NAME}",
  "versionCode": ${VERSION_CODE},
  "filename": "Earshot-${VERSION_NAME}.apk",
  "sha256": "${APK_SHA256}",
  "size": ${APK_SIZE}
}
EOF

echo "✓ Built & verified signed APK: $VERSIONED_APK ($(du -h "$VERSIONED_APK" | awk '{print $1}'))"
echo "  SHA-256: $APK_SHA256"
echo "  Metadata: $DIST_DIR/latest.json"
