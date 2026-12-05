#!/usr/bin/env bash
# Nothing Pilot — Ed25519 Release Manifest Key Generator & Signer (CryptoKit, zero dependencies)
# Usage:
#   ./scripts/release-key.sh --init              # creates ~/.config/nothing-pilot/release-ed25519.key (0600) & updates Resources/release-pubkey.txt
#   ./scripts/release-key.sh --sign <file>       # writes <file>.sig containing base64 Ed25519 signature
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
KEY_DIR="$HOME/.config/nothing-pilot"
KEY_FILE="${NP_RELEASE_KEY:-$KEY_DIR/release-ed25519.key}"
PUBKEY_OUT="$REPO_ROOT/macos/NothingPilotApp/Resources/release-pubkey.txt"

CMD="${1:-}"
case "$CMD" in
  --init)
    mkdir -p "$KEY_DIR"
    chmod 700 "$KEY_DIR"
    if [ -f "$KEY_FILE" ]; then
      echo "Key already exists at $KEY_FILE (refusing to overwrite). Delete it manually to rotate." >&2
      exit 1
    fi
    swift - "$KEY_FILE" "$PUBKEY_OUT" <<'SWIFT'
import Foundation
import CryptoKit

let args = CommandLine.arguments
let keyPath = args[1]
let pubPath = args[2]
let priv = Curve25519.Signing.PrivateKey()
let privB64 = priv.rawRepresentation.base64EncodedString() + "\n"
let pubB64 = priv.publicKey.rawRepresentation.base64EncodedString() + "\n"
try privB64.write(toFile: keyPath, atomically: true, encoding: .utf8)
try pubB64.write(toFile: pubPath, atomically: true, encoding: .utf8)
print("✓ Created Ed25519 key pair")
print("  Private (0600, BACK UP OFFLINE): \(keyPath)")
print("  Public  (bundled in Mac app):    \(pubPath)")
SWIFT
    chmod 600 "$KEY_FILE"
    ;;
  --sign)
    TARGET="${2:-}"
    if [ -z "$TARGET" ] || [ ! -f "$TARGET" ]; then
      echo "Usage: $0 --sign <manifest-file>" >&2
      exit 1
    fi
    if [ ! -f "$KEY_FILE" ]; then
      echo "ERROR: Private key not found at $KEY_FILE. Run '$0 --init' first." >&2
      exit 1
    fi
    swift - "$KEY_FILE" "$TARGET" "${TARGET}.sig" <<'SWIFT'
import Foundation
import CryptoKit

let args = CommandLine.arguments
let privB64 = try String(contentsOfFile: args[1], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
guard let privData = Data(base64Encoded: privB64) else {
    fputs("ERROR: Invalid base64 private key\n", stderr)
    exit(1)
}
let priv = try Curve25519.Signing.PrivateKey(rawRepresentation: privData)
let payload = try Data(contentsOf: URL(fileURLWithPath: args[2]))
let sig = try priv.signature(for: payload)
try (sig.base64EncodedString() + "\n").write(toFile: args[3], atomically: true, encoding: .utf8)
print("✓ Signed \(args[2]) -> \(args[3])")
SWIFT
    ;;
  *)
    echo "Usage: $0 --init | --sign <file>" >&2
    exit 1
    ;;
esac
