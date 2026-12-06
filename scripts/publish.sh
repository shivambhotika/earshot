#!/usr/bin/env bash
# Earshot — One-Command OTA Publisher (Pinned-cert .zip + APK + Ed25519-signed manifest)
# Usage: ./scripts/publish.sh <version> [--beta] [--no-site-deploy] [--hotfix "<reason>"]
set -euo pipefail

BRAND_NAME="Earshot"
VERSION="${1:-}"
CHANNEL="stable"
HOTFIX_REASON=""
NO_SITE_DEPLOY="false"
shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --beta) CHANNEL="beta"; shift ;;
    --no-site-deploy) NO_SITE_DEPLOY="true"; shift ;;
    --hotfix) HOTFIX_REASON="${2:-}"; shift 2 ;;
    --allow-adhoc)
      echo "ERROR (Part C): Ad-hoc builds cannot be published (use ./scripts/release.sh --allow-adhoc for local tests only)." >&2
      exit 1
      ;;
    *) shift ;;
  esac
done
if [ -z "$VERSION" ] || [ "$VERSION" = "--beta" ]; then
  echo "Usage: ./scripts/publish.sh <version> [--beta] [--no-site-deploy] [--hotfix \"<reason>\"]" >&2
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
  # Prefer existing pinned certificate (Nothing Pilot Local Signer or existing Apple Development cert)
  LOCAL_SIGNER="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Nothing Pilot Local Signer\)".*/\1/p' | head -n 1 || true)"
  if [ -n "$LOCAL_SIGNER" ]; then
    export NP_SIGN_IDENTITY="$LOCAL_SIGNER"
  else
    FOUND_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1 || true)"
    [ -n "$FOUND_ID" ] && export NP_SIGN_IDENTITY="$FOUND_ID"
  fi
fi

export NP_SCRATCH_ROOT="/tmp/np-release-${VERSION}"

# S9: Require 24h in beta before promoting to stable unless --hotfix "<reason>" is provided
if [ "$CHANNEL" = "stable" ] && [ -z "$HOTFIX_REASON" ]; then
  BETA_MANIFEST="$REPO_ROOT/site/release-beta.json"
  if [ ! -f "$BETA_MANIFEST" ]; then
    echo "ERROR (S9): Refusing to publish stable without a 24h beta bake (site/release-beta.json not found)." >&2
    exit 1
  fi
  BETA_AGE_OK="$(python3 - "$BETA_MANIFEST" <<'PY'
import json, sys, datetime
with open(sys.argv[1]) as f:
    d = json.load(f)
ts = d.get("publishedAt", "")
if not ts:
    print("no"); sys.exit(0)
dt = datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
age_hours = (datetime.datetime.now(datetime.timezone.utc) - dt).total_seconds() / 3600.0
print("yes" if age_hours >= 24.0 else f"no ({age_hours:.1f}h)")
PY
)"
  if [ "$BETA_AGE_OK" != "yes" ]; then
    echo "ERROR (S9): Beta release is less than 24 hours old (${BETA_AGE_OK})." >&2
    exit 1
  fi
fi

# 1. Regenerate site metadata + build & sign release artifacts (never ad-hoc!)
python3 "$REPO_ROOT/site/scripts/changelog.py"
python3 "$REPO_ROOT/site/scripts/devices.py"
if [ "$CHANNEL" = "beta" ]; then
  bash "$SCRIPT_DIR/release.sh" "$VERSION" --beta
else
  bash "$SCRIPT_DIR/release.sh" "$VERSION"
fi

OUT_DIR="$REPO_ROOT/dist/release-${VERSION}"
ZIP_OUT="$OUT_DIR/${BRAND_NAME}-${VERSION}.zip"
SHA_OUT="$ZIP_OUT.sha256"
APK_OUT="$OUT_DIR/NothingPilot-${VERSION}.apk"

# 2. Publish GitHub Release FIRST so download URLs return 200 before manifests update
GH_FLAGS=()
if [ "$CHANNEL" = "beta" ]; then
  GH_FLAGS+=(--prerelease)
fi
if gh release view "v${VERSION}" >/dev/null 2>&1; then
  echo "→ Updating existing GitHub release v${VERSION}"
  gh release upload "v${VERSION}" "$ZIP_OUT" "$SHA_OUT" "$APK_OUT" --clobber
else
  echo "→ Creating GitHub release v${VERSION} (channel: ${CHANNEL})"
  gh release create "v${VERSION}" "$ZIP_OUT" "$SHA_OUT" "$APK_OUT" \
    --title "${BRAND_NAME} v${VERSION}" \
    --notes-file "$REPO_ROOT/CHANGELOG.md" \
    ${GH_FLAGS[@]+"${GH_FLAGS[@]}"}
fi

# 3. Commit & push updated manifest + .sig (beta NEVER touches site/release.json!
#    Promoting to stable also advances site/release-beta.json so beta users never fall behind stable.)
if [ "$CHANNEL" = "beta" ]; then
  git add site/release-beta.json site/release-beta.json.sig site/changelog.html site/assets/devices.json
else
  cp site/release.json site/release-beta.json
  cp site/release.json.sig site/release-beta.json.sig
  git add site/release.json site/release.json.sig site/release-beta.json site/release-beta.json.sig site/changelog.html site/assets/devices.json
fi
if ! git diff --cached --quiet; then
  MSG="chore(release): publish v${VERSION} (${CHANNEL}) signed OTA manifest"
  if [ -n "$HOTFIX_REASON" ]; then MSG="${MSG} [hotfix: ${HOTFIX_REASON}]"; fi
  git commit -m "$MSG"
  git push origin main
fi

# 4. Deploy site/ to Vercel unless --no-site-deploy was passed
if [ "$NO_SITE_DEPLOY" != "true" ]; then
  (cd "$REPO_ROOT/site" && vercel --prod --yes)
  echo ""
  echo "✓ ${BRAND_NAME} v${VERSION} (${CHANNEL}) is LIVE on GitHub and Vercel!"
else
  echo ""
  echo "✓ ${BRAND_NAME} v${VERSION} (${CHANNEL}) published to GitHub + signed manifest committed (site deploy skipped)."
fi
