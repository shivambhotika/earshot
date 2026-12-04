#!/usr/bin/env bash
# Builds a real, signed, installable NothingPilot.apk directly with Android SDK 35 (zero Gradle bloat).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BUILD_TOOLS="$SDK/build-tools/35.0.0"
PLATFORM="$SDK/platforms/android-35/android.jar"

BUILD_DIR="$SCRIPT_DIR/build"
DIST_DIR="$SCRIPT_DIR/dist"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/classes" "$BUILD_DIR/dex" "$DIST_DIR"

# 1. Compile all Java sources -> bytecode (Java 11 target for d8 compatibility)
javac -source 11 -target 11 \
  -classpath "$PLATFORM" \
  -d "$BUILD_DIR/classes" \
  "$SCRIPT_DIR"/src/com/nothingpilot/mobile/*.java

# 2. Convert bytecode -> Android DEX (space-safe paths!)
(cd "$BUILD_DIR/classes" && "$BUILD_TOOLS/d8" --lib "$PLATFORM" --output "$BUILD_DIR/dex" com/nothingpilot/mobile/*.class)

# 3. Compile resources (Ear Prompt launcher icons) and package them with the manifest
"$BUILD_TOOLS/aapt2" compile --dir "$SCRIPT_DIR/res" -o "$BUILD_DIR/res.zip"
"$BUILD_TOOLS/aapt2" link \
  -o "$BUILD_DIR/unaligned.apk" \
  -I "$PLATFORM" \
  --manifest "$SCRIPT_DIR/AndroidManifest.xml" \
  "$BUILD_DIR/res.zip" \
  --min-sdk-version 26 \
  --target-sdk-version 35

# 4. Inject classes.dex into APK
(cd "$BUILD_DIR/dex" && zip -q -u "$BUILD_DIR/unaligned.apk" classes.dex)

# 5. Align APK
"$BUILD_TOOLS/zipalign" -f 4 "$BUILD_DIR/unaligned.apk" "$BUILD_DIR/aligned.apk"

# 6. Sign with debug keystore (creates one automatically if missing)
KEYSTORE="$HOME/.android/debug.keystore"
mkdir -p "$HOME/.android"
if [ ! -f "$KEYSTORE" ]; then
  keytool -genkey -v -keystore "$KEYSTORE" -storepass android \
    -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 \
    -validity 10000 -dname "CN=NothingPilot,O=Android,C=US" >/dev/null 2>&1
fi

"$BUILD_TOOLS/apksigner" sign \
  --ks "$KEYSTORE" \
  --ks-pass pass:android \
  --key-pass pass:android \
  --out "$DIST_DIR/NothingPilot.apk" \
  "$BUILD_DIR/aligned.apk"

"$BUILD_TOOLS/apksigner" verify "$DIST_DIR/NothingPilot.apk"
echo "✓ Built & verified signed APK: $DIST_DIR/NothingPilot.apk ($(du -h "$DIST_DIR/NothingPilot.apk" | awk '{print $1}'))"
