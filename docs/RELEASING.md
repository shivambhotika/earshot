# Releasing Nothing Pilot

## 1. Create a Reusable Self-Signed Certificate (Recommended)

Ad-hoc signatures (`codesign --sign -`) produce a different CDHash on every build, which makes macOS re-prompt for Bluetooth, Microphone, Speech Recognition, and Automation permissions after each update.

To avoid that without a paid Apple Developer account:

1. Open **Keychain Access** on your Mac.
2. In the menu bar, choose **Keychain Access → Certificate Assistant → Create a Certificate…**
3. Set:
   - **Name:** `Nothing Pilot Local Signer` (or any name you prefer)
   - **Identity Type:** Self Signed Root
   - **Certificate Type:** **Code Signing**
4. Click **Create**, then **Done**.

## 2. Build & Package a Release

```bash
chmod +x scripts/release.sh
NP_SIGN_IDENTITY="Nothing Pilot Local Signer" ./scripts/release.sh 0.1.0
```

For stable Android APK updates across releases, also set your release keystore:

```bash
export NP_KEYSTORE="$HOME/.config/nothing-pilot/release.keystore"
export NP_KEYSTORE_PASS="your-keystore-password"
```

The script will:
1. Build and sign the Android APK.
2. Build `Nothing Pilot.app` in release mode and sign it.
3. Archive `NothingPilot-<version>-macos.zip` with `ditto` and write `.sha256`.
4. Update `site/release.json` with the version, URLs, size, and SHA-256.
5. Print the exact `gh release create` command without running it.

## 3. Publish the Release

1. Commit the updated `site/release.json` (and deploy `site/` to Vercel).
2. Run the `gh release create v<version> ...` command printed by `scripts/release.sh`.
3. Verify the one-line installer on macOS:
   ```bash
   curl -fsSL https://nothing-pilot.vercel.app/install | head -5
   ```
