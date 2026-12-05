package com.nothingpilot.mobile;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Zero-dependency AES-256-GCM payload cipher for Mac <-> Android E2EE mesh (`X-Pilot-Enc: 1`).
 * Wire format matches Swift `BridgePayloadCipher`: Base64(12-byte nonce || ciphertext || 16-byte GCM tag).
 * Used with Encrypt-then-MAC (`X-Pilot-Sig` signs the Base64 ciphertext bytes).
 */
public final class PilotCrypto {
    private static final int NONCE_LEN = 12;
    private static final int TAG_BITS = 128;
    private static final SecureRandom RNG = new SecureRandom();

    private static SecretKeySpec deriveKey(String pairingKeyBase64) throws Exception {
        byte[] raw = null;
        try {
            raw = Base64.getDecoder().decode(pairingKeyBase64.trim());
        } catch (IllegalArgumentException ignored) {}
        if (raw == null || raw.length != 32) {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            raw = md.digest(pairingKeyBase64.getBytes(StandardCharsets.UTF_8));
        }
        return new SecretKeySpec(raw, "AES");
    }

    public static String encryptBase64(String plaintextUtf8, String pairingKeyBase64) throws Exception {
        byte[] nonce = new byte[NONCE_LEN];
        RNG.nextBytes(nonce);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, deriveKey(pairingKeyBase64), new GCMParameterSpec(TAG_BITS, nonce));
        byte[] ctAndTag = cipher.doFinal(plaintextUtf8.getBytes(StandardCharsets.UTF_8));
        byte[] combined = new byte[NONCE_LEN + ctAndTag.length];
        System.arraycopy(nonce, 0, combined, 0, NONCE_LEN);
        System.arraycopy(ctAndTag, 0, combined, NONCE_LEN, ctAndTag.length);
        return Base64.getEncoder().encodeToString(combined);
    }

    public static String decryptBase64(String base64Combined, String pairingKeyBase64) throws Exception {
        byte[] combined = Base64.getDecoder().decode(base64Combined.trim());
        if (combined.length < NONCE_LEN + 16) {
            throw new IllegalArgumentException("Ciphertext too short");
        }
        byte[] nonce = Arrays.copyOfRange(combined, 0, NONCE_LEN);
        byte[] ctAndTag = Arrays.copyOfRange(combined, NONCE_LEN, combined.length);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, deriveKey(pairingKeyBase64), new GCMParameterSpec(TAG_BITS, nonce));
        byte[] plain = cipher.doFinal(ctAndTag);
        return new String(plain, StandardCharsets.UTF_8);
    }
}
