# Releasing Earshot

Earshot ships signed and Apple-notarized macOS `.dmg` + updater `.zip` builds, signed Android APKs, and Ed25519-signed OTA manifests (`/release.json` for stable, `/release-beta.json` for beta).

---

## 1. One-time Apple Developer setup (User Checklist)

Before promoting **1.0.0** to **stable**, complete these steps once on your release Mac:

1. **Join the Apple Developer Program** (\$99/year) at https://developer.apple.com/programs/.
2. **Create a Developer ID Application certificate** in Apple Developer → Certificates, Identifiers & Profiles → Certificates → `+` → **Developer ID Application**, download it, and double-click to import it into your login Keychain.
   - Verify with:
     ```bash
     security find-identity -v -p codesigning
     ```
     You should see `"Developer ID Application: Your Name (TEAMID)"`.
3. **Store notarization credentials** (App Store Connect API key or Apple ID app-specific password) in your login Keychain under the profile name `earshot-notary` (never committed):
   ```bash
   xcrun notarytool store-credentials earshot-notary \
     --apple-id "you@example.com" \
     --team-id "YOUR_TEAM_ID" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```
   Verify with:
   ```bash
   xcrun notarytool history --keychain-profile earshot-notary
   ```

---

## 2. Packaging & publishing

### Beta channel (safe for testing, including `--allow-adhoc` before Developer ID)

```bash
./scripts/publish.sh 1.0.0 --beta
# Or without Developer ID yet:
./scripts/publish.sh 1.0.0 --beta --allow-adhoc --no-site-deploy
```

- Builds `Earshot-1.0.0.dmg`, `Earshot-1.0.0-macos.zip`, and `NothingPilot-1.0.0.apk`.
- Signs individually inside-out with Hardened Runtime + `Earshot.entitlements` (never `--deep`).
- Publishes a GitHub **prerelease** and updates `site/release-beta.json` + `.sig`.
- **Never** touches `site/release.json` or Homebrew.

### Stable channel (requires Developer ID + Apple notarization + 24h beta bake)

```bash
export NP_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
./scripts/publish.sh 1.0.0
```

- `scripts/release.sh` signs inside-out, notarizes & staples both `Earshot-1.0.0.dmg` and `Earshot.app`, and verifies with `spctl --assess --type execute`.
- `scripts/publish.sh` **refuses** to promote any unnotarized or ad-hoc build to stable, and enforces the 24-hour beta bake gate (overridable only with `--hotfix "<reason>"`).
- Updates `site/release.json` + `.sig`, updates the Homebrew cask, and deploys `site/` to Vercel.

---

## 3. Domain & update continuity (12-month rule)

- **Keep `nothing-pilot.vercel.app` alive for at least 12 months** after launching any new domain (e.g. `earshot.app`), serving `/release.json` and `/release.json.sig` so 0.x installs can seamlessly upgrade to Earshot 1.0.0.
- The updater checks `Brand.updateBaseURLs` (new domain first, `nothing-pilot.vercel.app` fallback), verifies the Ed25519 manifest signature, verifies SHA-256, and verifies signing Team ID continuity (allowing the one-time `"signingTransition": "developer-id"` transition when signed by the Ed25519 key).
- **Never commit** `.keys/`, `~/.config/nothing-pilot/`, or any `.p12`, `.jks`, `.pass`, or `.key` file.
