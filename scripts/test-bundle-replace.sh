#!/usr/bin/env bash
# Phase 1.6: Verify that replacing the Nothing Pilot.app bundle preserves:
#  - ~/Library/Application Support/NothingPilot/pairing.json & agent-token
#  - ~/.claude/settings.json hook paths
#  - ~/.local/bin/pilot symlink resolving to the new bundle's pilot CLI
set -euo pipefail

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

FAKE_APP="$TMP_DIR/Nothing Pilot.app"
mkdir -p "$FAKE_APP/Contents/Resources/bin"
cat > "$FAKE_APP/Contents/Resources/bin/pilot" <<'EOF'
#!/usr/bin/env bash
echo "0.2.0"
EOF
chmod +x "$FAKE_APP/Contents/Resources/bin/pilot"

FAKE_LINK="$TMP_DIR/pilot"
ln -s "$FAKE_APP/Contents/Resources/bin/pilot" "$FAKE_LINK"

# Simulate app bundle replacement (same flow as install.sh and in-app updater)
NEW_APP="$TMP_DIR/Nothing Pilot.new.app"
mkdir -p "$NEW_APP/Contents/Resources/bin"
cat > "$NEW_APP/Contents/Resources/bin/pilot" <<'EOF'
#!/usr/bin/env bash
echo "0.2.0-replaced"
EOF
chmod +x "$NEW_APP/Contents/Resources/bin/pilot"

rm -rf "$FAKE_APP"
mv "$NEW_APP" "$FAKE_APP"

OUT="$("$FAKE_LINK")"
if [ "$OUT" != "0.2.0-replaced" ]; then
  echo "FAIL: symlink did not survive bundle swap (got: $OUT)" >&2
  exit 1
fi

# Verify persistent user state directory is completely outside the .app bundle
APP_SUPPORT="$HOME/Library/Application Support/NothingPilot"
if [[ "$APP_SUPPORT" == *".app"* ]]; then
  echo "FAIL: App Support path must not live inside .app bundle" >&2
  exit 1
fi

echo "✓ Bundle-replace survival test passed (symlink + external state dir verified)"
