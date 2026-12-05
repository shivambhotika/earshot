# Releasing Nothing Pilot

## 1. One-Time Signing Setup & Offline Backups

### Mac Code Signing Identity (Required)
Ad-hoc signatures (`codesign --sign -`) produce a different CDHash on every build, which makes macOS re-prompt for Bluetooth, Microphone, Speech Recognition, and Automation permissions after each update.

`scripts/release.sh` refuses to package without `NP_SIGN_IDENTITY` (pass `--allow-adhoc` for local test builds only).

To create a reusable self-signed certificate without a paid Apple Developer account:
1. Open **Keychain Access** on your Mac.
2. Choose **Keychain Access → Certificate Assistant → Create a Certificate…**
3. Set **Name:** `Nothing Pilot Local Signer`, **Identity Type:** Self Signed Root, **Certificate Type:** **Code Signing**.
4. Click **Create**, then **Done**, and back up the certificate/private key (`.p12`) offline.

### Android Release Keystore (Pinned in `scripts/release-pins.txt`)
Android refuses in-place updates if the signing certificate changes. `scripts/release.sh` verifies the built APK's SHA-256 certificate digest against `scripts/release-pins.txt` and aborts on mismatch.

- **v0.1.0 Keystore:** `~/Library/Application Support/NothingPilot/release-keystore.jks`
- **Pinned SHA-256:** `4dde1a14732c3905569673be49b5b44be5578cf5321cc25a5ce3eb8909bc275e`
- **Action:** Back up `release-keystore.jks` and its password offline in a password manager.

### Ed25519 Manifest Signing Key (In-App Updater)
Starting in v0.2.0, the Mac app verifies `site/release.json` against `site/release.json.sig` using an embedded Ed25519 public key (`macos/NothingPilotApp/Resources/release-pubkey.txt`).

Initialize once before packaging:
```bash
./scripts/release-key.sh --init
```
This writes `~/.config/nothing-pilot/release-ed25519.key` (`0600`) and updates `macos/NothingPilotApp/Resources/release-pubkey.txt`. **Back up `release-ed25519.key` offline** and never commit it to git.

## 2. Build & Package a Release

```bash
export NP_SIGN_IDENTITY="Nothing Pilot Local Signer"
export NP_KEYSTORE="$HOME/Library/Application Support/NothingPilot/release-keystore.jks"
export NP_KEYSTORE_PASS="<your-keystore-password>"

./scripts/release.sh 0.2.0
```

`scripts/release.sh` will:
1. Build and sign `NothingPilot-<version>.apk` and verify its cert matches `scripts/release-pins.txt`.
2. Build `Nothing Pilot.app` (with `pilot` CLI and `release-pubkey.txt`) and sign it with `NP_SIGN_IDENTITY`.
3. Zip `NothingPilot-<version>-macos.zip` with `ditto` and write `.sha256`.
4. Write schema-2 `site/release.json` and sign `site/release.json.sig`.
5. Regenerate `site/changelog.html` and `site/assets/devices.json` if needed, and print the `gh release create` command without running it.

## 3. Exact 5-Step Publish Order (Never Point Site at Missing Assets!)

1. **Create the GitHub Release first** (uploads zip, `.sha256`, and APK so download URLs return 200):
   ```bash
   gh release create v0.2.0 \
     "dist/release-0.2.0/NothingPilot-0.2.0-macos.zip" \
     "dist/release-0.2.0/NothingPilot-0.2.0-macos.zip.sha256" \
     "dist/release-0.2.0/NothingPilot-0.2.0.apk" \
     --title "Nothing Pilot v0.2.0" \
     --notes-file CHANGELOG.md
   ```
2. **Update the Homebrew tap** (`shivambhotika/homebrew-tap` → `Casks/nothing-pilot.rb` with the new `version` and `sha256`) and push.
3. **Commit `site/release.json` and `site/release.json.sig`** on `main` and push.
4. **Deploy `site/` to Vercel** (`vercel --prod` from `site/`).
5. **Verify live endpoints:**
   ```bash
   curl -fsSL https://nothing-pilot.vercel.app/release.json
   curl -fsSL https://nothing-pilot.vercel.app/release.json.sig
   curl -fsSL https://nothing-pilot.vercel.app/install | head -5
   ```
