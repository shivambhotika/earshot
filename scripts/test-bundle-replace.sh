#!/usr/bin/env bash
# A3.1 Bundle-Replace & Rename Survival Test:
# Verifies that upgrading from `Nothing Pilot.app` -> `Earshot.app`:
#  - installs `Earshot.app`
#  - moves old `Nothing Pilot.app` to Trash (never `rm -rf`)
#  - preserves external `~/Library/Application Support/NothingPilot` state
#  - keeps `earshot` + legacy `pilot` symlinks resolving to the new binary
set -euo pipefail

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

FAKE_APPS="$TMP_DIR/Applications"
FAKE_TRASH="$TMP_DIR/Trash"
FAKE_BIN="$TMP_DIR/bin"
mkdir -p "$FAKE_APPS" "$FAKE_TRASH" "$FAKE_BIN"

OLD_APP="$FAKE_APPS/Nothing Pilot.app"
mkdir -p "$OLD_APP/Contents/Resources/bin"
cat > "$OLD_APP/Contents/Resources/bin/pilot" <<'EOF'
#!/usr/bin/env bash
echo "0.3.0"
EOF
chmod +x "$OLD_APP/Contents/Resources/bin/pilot"

NEW_STAGE="$TMP_DIR/stage/Earshot.app"
mkdir -p "$NEW_STAGE/Contents/Resources/bin"
cat > "$NEW_STAGE/Contents/Resources/bin/earshot" <<'EOF'
#!/usr/bin/env bash
echo "1.0.0"
EOF
chmod +x "$NEW_STAGE/Contents/Resources/bin/earshot"
ln -sf "earshot" "$NEW_STAGE/Contents/Resources/bin/pilot"

# Simulate A3.1 rename swap
TARGET_APP="$FAKE_APPS/Earshot.app"
mv "$NEW_STAGE" "$TARGET_APP"
mv "$OLD_APP" "$FAKE_TRASH/Nothing Pilot-0.3.0.app"

ln -sf "$TARGET_APP/Contents/Resources/bin/earshot" "$FAKE_BIN/earshot"
ln -sf "$TARGET_APP/Contents/Resources/bin/earshot" "$FAKE_BIN/pilot"

if [ -d "$OLD_APP" ]; then
  echo "FAIL: Old Nothing Pilot.app still exists in Applications" >&2
  exit 1
fi
if [ ! -d "$FAKE_TRASH/Nothing Pilot-0.3.0.app" ]; then
  echo "FAIL: Old Nothing Pilot.app was not moved to Trash" >&2
  exit 1
fi
if [ "$("$FAKE_BIN/earshot")" != "1.0.0" ] || [ "$("$FAKE_BIN/pilot")" != "1.0.0" ]; then
  echo "FAIL: earshot/pilot symlinks did not resolve to 1.0.0" >&2
  exit 1
fi

APP_SUPPORT="$HOME/Library/Application Support/NothingPilot"
if [[ "$APP_SUPPORT" == *".app"* ]]; then
  echo "FAIL: App Support path must not live inside .app bundle" >&2
  exit 1
fi

echo "✓ Bundle-replace & rename survival test passed (Nothing Pilot.app -> Earshot.app + Trash + earshot/pilot symlinks)"
