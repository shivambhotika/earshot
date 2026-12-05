#!/usr/bin/env bash
# Nothing Pilot — One-Command OTA Publisher
# Usage: ./scripts/publish.sh <version>   (e.g. ./scripts/publish.sh 0.2.1)
# Builds & signs Mac + Android, creates the GitHub Release, updates Homebrew tap,
# commits & pushes site/release.json + .sig, and deploys site/ to Vercel.
# Every Mac & Android user then gets an automatic 1-click / 1-tap OTA update prompt!
set -euo pipefail

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  echo "Usage: ./scripts/publish.sh <version>   (e.g. ./scripts/publish.sh 0.2.1)" >&2
  exit 1
fi

export PATH="/opt/homebrew/opt/openjdk@17/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

# Auto-load local signing keys from .keys/ or Application Support
if [ -z "${NP_KEYSTORE:-}" ]; then
  if [ -f "$REPO_ROOT/.keys/release-keystore.jks" ]; then
    export NP_KEYSTORE="$REPO_ROOT/.keys/release-keystore.jks"
  elif [ -f "$HOME/Library/Application Support/NothingPilot/release-keystore.jks" ]; then
    export NP_KEYSTORE="$HOME/Library/Application Support/NothingPilot/release-keystore.jks"
  fi
fi
if [ -z "${NP_KEYSTORE_PASS:-}" ]; then
  if [ -f "$REPO_ROOT/.keys/release-keystore.pass" ]; then
    export NP_KEYSTORE_PASS="$(tr -d '\r\n' < "$REPO_ROOT/.keys/release-keystore.pass")"
  elif [ -f "$HOME/Library/Application Support/NothingPilot/release-keystore.pass" ]; then
    export NP_KEYSTORE_PASS="$(tr -d '\r\n' < "$HOME/Library/Application Support/NothingPilot/release-keystore.pass")"
  fi
fi
if [ -z "${NP_RELEASE_KEY:-}" ] && [ -f "$REPO_ROOT/.keys/release-ed25519.key" ]; then
  export NP_RELEASE_KEY="$REPO_ROOT/.keys/release-ed25519.key"
fi
if [ -z "${NP_SIGN_IDENTITY:-}" ]; then
  # Pick first Apple Development or local code-signing cert if present
  FOUND_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1 || true)"
  if [ -n "$FOUND_ID" ]; then
    export NP_SIGN_IDENTITY="$FOUND_ID"
  fi
fi

# Use fast /tmp scratch dir so iCloud Desktop never stalls SwiftPM
export NP_SCRATCH_ROOT="/tmp/np-release-${VERSION}"

# 1. Regenerate site metadata + build & sign release artifacts
python3 "$REPO_ROOT/site/scripts/changelog.py"
python3 "$REPO_ROOT/site/scripts/devices.py"
bash "$SCRIPT_DIR/release.sh" "$VERSION"

OUT_DIR="$REPO_ROOT/dist/release-${VERSION}"
ZIP_OUT="$OUT_DIR/NothingPilot-${VERSION}-macos.zip"
SHA_OUT="$ZIP_OUT.sha256"
APK_OUT="$OUT_DIR/NothingPilot-${VERSION}.apk"
SHA256="$(awk '{print $1}' "$SHA_OUT")"

# 2. Publish GitHub Release FIRST so download URLs return 200 before site updates
if gh release view "v${VERSION}" >/dev/null 2>&1; then
  echo "→ Updating existing GitHub release v${VERSION}"
  gh release upload "v${VERSION}" "$ZIP_OUT" "$SHA_OUT" "$APK_OUT" --clobber
else
  echo "→ Creating GitHub release v${VERSION}"
  gh release create "v${VERSION}" "$ZIP_OUT" "$SHA_OUT" "$APK_OUT" \
    --title "Nothing Pilot v${VERSION}" \
    --notes-file "$REPO_ROOT/CHANGELOG.md"
fi

# 3. Update Homebrew tap cask
TAP_DIR="/tmp/np-homebrew-tap"
rm -rf "$TAP_DIR"
gh repo clone shivambhotika/homebrew-tap "$TAP_DIR"
cat > "$TAP_DIR/Casks/nothing-pilot.rb" <<EOF
cask "nothing-pilot" do
  version "${VERSION}"
  sha256 "${SHA256}"

  url "https://github.com/shivambhotika/nothing-pilot/releases/download/v#{version}/NothingPilot-#{version}-macos.zip"
  name "Nothing Pilot"
  desc "macOS notch cockpit for Nothing & CMF buds and AI coding agents"
  homepage "https://nothing-pilot.vercel.app"

  depends_on macos: ">= :sonoma"

  app "Nothing Pilot.app"
  binary "#{appdir}/Nothing Pilot.app/Contents/Resources/bin/pilot"

  zap trash: [
    "~/Library/Application Support/NothingPilot",
    "~/Library/Preferences/com.nothingpilot.app.plist",
  ]
end
EOF
(cd "$TAP_DIR" && git add Casks/nothing-pilot.rb && (git diff --cached --quiet || (git commit -m "chore(cask): bump nothing-pilot to ${VERSION}" && git push)))
rm -rf "$TAP_DIR"

# 4. Commit & push updated release.json + release.json.sig
git add site/release.json site/release.json.sig site/changelog.html site/assets/devices.json
if ! git diff --cached --quiet; then
  git commit -m "chore(release): publish v${VERSION} signed OTA manifest"
  git push origin main
fi

# 5. Deploy site/ to Vercel so OTA endpoints go live immediately
(cd "$REPO_ROOT/site" && vercel --prod --yes)

echo ""
echo "✓ Nothing Pilot v${VERSION} is LIVE on GitHub, Homebrew, and Vercel!"
echo "  Mac & Android users will automatically see the OTA update prompt."
