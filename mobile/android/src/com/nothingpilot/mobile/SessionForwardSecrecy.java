package com.nothingpilot.mobile;

import java.nio.charset.StandardCharsets;
import java.util.Base64;

/**
 * Build 1.2: Ephemeral X25519 Forward-Secret Session Key Derivation (RAM-only).
 * Matches Swift `ForwardSecrecySessionStore.deriveSessionSchedule` and JS `EarshotPairV3.deriveForwardSecretMasterKey`.
 */
public final class SessionForwardSecrecy {
    private static final String HKDF_SALT_PREFIX = "earshot-fs-v3:";
    private static final byte[] HKDF_INFO = "earshot-fs-master".getBytes(StandardCharsets.UTF_8);

    private SessionForwardSecrecy() {}

    public static String deriveForwardSecretMasterKeyBase64(
            byte[] clientPrivateKey32,
            String macEphemeralPubKeyBase64,
            String sessionID
    ) throws Exception {
        byte[] macPub = Base64.getDecoder().decode(macEphemeralPubKeyBase64.trim());
        if (macPub.length != 32) {
            throw new IllegalArgumentException("Invalid X25519 public key length");
        }
        byte[] shared = PairingClaimV3.x25519(clientPrivateKey32, macPub);
        byte[] salt = (HKDF_SALT_PREFIX + sessionID).getBytes(StandardCharsets.UTF_8);
        byte[] master = BridgeCryptoV2.hkdfSha256(shared, salt, HKDF_INFO, 32);
        return Base64.getEncoder().encodeToString(master);
    }
}
