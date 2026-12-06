# Releasing Earshot

Earshot is a free, open-source project with **no paid Apple Developer account**, no notarization, and no DMG. Every release ships `Earshot-<version>.zip` signed inside-out with the existing pinned signing certificate, `NothingPilot-<version>.apk` signed with the pinned Android keystore, and an Ed25519-signed OTA manifest (`/release.json` for stable, `/release-beta.json` for beta).

---

## 1. Signing certificates (Never rotate!)

Changing the macOS signing certificate resets Bluetooth/Mic/Speech permissions and breaks macOS Keychain access (Part B2). Always sign with the **same existing certificate** pinned in `scripts/release-pins.txt`:

- **Pinned macOS certificate SHA-256 (`MAC_CERT_SHA256`):**
  `4da8c01d8f0eb78a4248c09bf732f9a8a3813d6a4c45b4ad980cf5350951070b`
- **Pinned Android keystore SHA-256 (`APK_CERT_SHA256`):**
  `4dde1a14732c3905569673be49b5b44be5578cf5321cc25a5ce3eb8909bc275e`

`scripts/release.sh` signs nested binaries (`earshot` CLI) and `Earshot.app` individually inside-out (no `--deep`), runs `codesign --verify --strict`, and aborts if the certificate fingerprint does not match `scripts/release-pins.txt`. Ad-hoc builds (`--allow-adhoc`) are allowed for local testing only — `scripts/publish.sh` refuses to publish ad-hoc builds.

*(If you fork Earshot and need your own reusable local certificate without a paid Apple Developer account: Keychain Access → Certificate Assistant → Create a Certificate → Name: `Nothing Pilot Local Signer`, Self Signed Root, Code Signing, then update `scripts/release-pins.txt` and `Brand.swift` in your fork.)*

---

## 2. Packaging & publishing

### Beta channel

```bash
./scripts/publish.sh 1.0.0 --beta
# Skip Vercel production deploy:
./scripts/publish.sh 1.0.0 --beta --no-site-deploy
```

- Builds `Earshot-1.0.0.zip` and `NothingPilot-1.0.0.apk`, verifies both certificate pins, signs `site/release-beta.json.sig`, and uploads to a GitHub **prerelease**.
- Never touches `site/release.json`.

### Stable channel (requires 24h beta bake unless `--hotfix "<reason>"`)

```bash
./scripts/publish.sh 1.0.0
```

- Publishes `Earshot-1.0.0.zip`, `Earshot-1.0.0.zip.sha256`, and `NothingPilot-1.0.0.apk` to GitHub Releases.
- Signs and commits `site/release.json` + `.sig` and deploys `site/` to Vercel.
- Homebrew is intentionally skipped in 1.0 because Homebrew deprecated `--no-quarantine`, so an unnotarized third-party cask cannot open cleanly without Gatekeeper friction.

---

## 3. Domain & update continuity (12-month rule)

- **Keep `nothing-pilot.vercel.app` alive for at least 12 months** after launching any new domain, serving `/release.json` and `/release.json.sig` so 0.x installs can seamlessly upgrade to Earshot 1.0.0.
- **Never commit** `.keys/`, `~/.config/nothing-pilot/`, or any `.p12`, `.jks`, `.pass`, or `.key` file.
