package com.nothingpilot.mobile;

import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Part B1: Pure RFC 7748 X25519 + HKDF-SHA256 + AES-256-GCM claim decryption for one-time QR pairing (v3).
 * Uses BigInteger Montgomery ladder so it works identically on Android API 26-35 and host JDK 17+.
 */
public final class PairingClaimV3 {
    public static final String LEGACY_LINK_ERROR =
            "This pairing link is from an older version. Scan the new code on your Mac.";

    private static final BigInteger P = BigInteger.ONE.shiftLeft(255).subtract(BigInteger.valueOf(19));
    private static final BigInteger A24 = BigInteger.valueOf(121665);
    private static final byte[] BASEPOINT = new byte[32];
    private static final SecureRandom RNG = new SecureRandom();

    static {
        BASEPOINT[0] = 9;
    }

    private PairingClaimV3() {}

    public static boolean isLegacyKeyLink(String rawUrl) {
        if (rawUrl == null) return false;
        String lower = rawUrl.toLowerCase();
        return lower.contains("#key=") || lower.contains("&key=");
    }

    public static byte[] generatePrivateKey() {
        byte[] k = new byte[32];
        RNG.nextBytes(k);
        return k;
    }

    public static byte[] publicKeyFromPrivate(byte[] privateKey32) {
        return x25519(privateKey32, BASEPOINT);
    }

    public static byte[] x25519(byte[] scalarBytes, byte[] uBytes) {
        byte[] k = Arrays.copyOf(scalarBytes, 32);
        k[0] &= (byte) 248;
        k[31] &= (byte) 127;
        k[31] |= (byte) 64;

        byte[] uCopy = Arrays.copyOf(uBytes, 32);
        uCopy[31] &= (byte) 127;

        BigInteger x1 = decodeLittleEndian(uCopy).mod(P);
        BigInteger x2 = BigInteger.ONE;
        BigInteger z2 = BigInteger.ZERO;
        BigInteger x3 = x1;
        BigInteger z3 = BigInteger.ONE;
        int swap = 0;

        for (int t = 254; t >= 0; t--) {
            int kt = (k[t >> 3] >> (t & 7)) & 1;
            swap ^= kt;
            if (swap != 0) {
                BigInteger tx = x2; x2 = x3; x3 = tx;
                BigInteger tz = z2; z2 = z3; z3 = tz;
            }
            swap = kt;

            BigInteger A = x2.add(z2).mod(P);
            BigInteger AA = A.multiply(A).mod(P);
            BigInteger B = x2.subtract(z2).mod(P);
            BigInteger BB = B.multiply(B).mod(P);
            BigInteger E = AA.subtract(BB).mod(P);
            BigInteger C = x3.add(z3).mod(P);
            BigInteger D = x3.subtract(z3).mod(P);
            BigInteger DA = D.multiply(A).mod(P);
            BigInteger CB = C.multiply(B).mod(P);
            BigInteger sum = DA.add(CB).mod(P);
            BigInteger diff = DA.subtract(CB).mod(P);
            x3 = sum.multiply(sum).mod(P);
            z3 = x1.multiply(diff.multiply(diff).mod(P)).mod(P);
            x2 = AA.multiply(BB).mod(P);
            z2 = E.multiply(AA.add(A24.multiply(E).mod(P)).mod(P)).mod(P);
        }
        if (swap != 0) {
            BigInteger tx = x2; x2 = x3; x3 = tx;
            BigInteger tz = z2; z2 = z3; z3 = tz;
        }
        BigInteger result = x2.multiply(z2.modPow(P.subtract(BigInteger.TWO), P)).mod(P);
        return encodeLittleEndian(result);
    }

    public static String decryptClaimResponseJson(
            byte[] phonePrivateKey32,
            String macEphemeralPubKeyBase64,
            String encryptedPayloadBase64,
            String token
    ) throws Exception {
        byte[] macPub = Base64.getDecoder().decode(macEphemeralPubKeyBase64.trim());
        byte[] combined = Base64.getDecoder().decode(encryptedPayloadBase64.trim());
        if (macPub.length != 32 || combined.length < 28) {
            throw new IllegalArgumentException("Invalid claim response");
        }
        byte[] sharedSecret = x25519(phonePrivateKey32, macPub);
        byte[] wrapKey = BridgeCryptoV2.hkdfSha256(
                sharedSecret,
                token.getBytes(StandardCharsets.UTF_8),
                "earshot-pair-v3".getBytes(StandardCharsets.UTF_8),
                32
        );
        byte[] nonce = Arrays.copyOfRange(combined, 0, 12);
        byte[] ctAndTag = Arrays.copyOfRange(combined, 12, combined.length);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(wrapKey, "AES"), new GCMParameterSpec(128, nonce));
        return new String(cipher.doFinal(ctAndTag), StandardCharsets.UTF_8);
    }

    private static BigInteger decodeLittleEndian(byte[] le) {
        byte[] be = new byte[le.length + 1];
        for (int i = 0; i < le.length; i++) {
            be[le.length - i] = le[i];
        }
        return new BigInteger(be);
    }

    private static byte[] encodeLittleEndian(BigInteger val) {
        byte[] be = val.toByteArray();
        byte[] out = new byte[32];
        int len = Math.min(be.length, 32);
        for (int i = 0; i < len; i++) {
            out[i] = be[be.length - 1 - i];
        }
        return out;
    }
}
