package com.nothingpilot.mobile;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Bridge v2 Security Core (Java/Android) — byte-for-byte compatible with Swift `BridgeCryptoV2.swift`.
 * Implements RFC 5869 HKDF-SHA256 key separation, canonical v2 signing, S1 Mac proof verification
 * (including 204 No Content), AES-256-GCM encryption with `k_enc`, S4 anonymous Bonjour ID,
 * and S7 approval `shown` content digest.
 */
public final class BridgeCryptoV2 {
    private static final byte[] HKDF_SALT = "nothing-pilot-v2".getBytes(StandardCharsets.UTF_8);
    private static final int NONCE_LEN = 12;
    private static final int TAG_BITS = 128;
    private static final SecureRandom RNG = new SecureRandom();

    public static final class KeySchedule {
        public final byte[] kSig;
        public final byte[] kEnc;
        public final byte[] kMacProof;

        public KeySchedule(String masterKeyBase64) throws Exception {
            byte[] ikm = masterKeyBytes(masterKeyBase64);
            this.kSig = hkdfSha256(ikm, HKDF_SALT, "np-v2-sig".getBytes(StandardCharsets.UTF_8), 32);
            this.kEnc = hkdfSha256(ikm, HKDF_SALT, "np-v2-enc".getBytes(StandardCharsets.UTF_8), 32);
            this.kMacProof = hkdfSha256(ikm, HKDF_SALT, "np-v2-proof".getBytes(StandardCharsets.UTF_8), 32);
        }
    }

    public static byte[] masterKeyBytes(String base64OrString) throws Exception {
        String trimmed = base64OrString == null ? "" : base64OrString.trim();
        try {
            byte[] raw = Base64.getDecoder().decode(trimmed);
            if (raw.length == 32) return raw;
        } catch (IllegalArgumentException ignored) {}
        return MessageDigest.getInstance("SHA-256").digest(trimmed.getBytes(StandardCharsets.UTF_8));
    }

    public static byte[] hmacSha256(byte[] key, byte[] message) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key, "HmacSHA256"));
        return mac.doFinal(message);
    }

    public static byte[] hkdfSha256(byte[] ikm, byte[] salt, byte[] info, int outLen) throws Exception {
        byte[] prk = hmacSha256(salt, ikm);
        byte[] okm = new byte[outLen];
        byte[] prev = new byte[0];
        int offset = 0;
        byte counter = 1;
        while (offset < outLen) {
            byte[] input = new byte[prev.length + info.length + 1];
            System.arraycopy(prev, 0, input, 0, prev.length);
            System.arraycopy(info, 0, input, prev.length, info.length);
            input[input.length - 1] = counter++;
            prev = hmacSha256(prk, input);
            int toCopy = Math.min(prev.length, outLen - offset);
            System.arraycopy(prev, 0, okm, offset, toCopy);
            offset += toCopy;
        }
        return okm;
    }

    public static String sha256Hex(byte[] data) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(data);
        return toHex(digest);
    }

    public static String sha256Hex(String utf8) throws Exception {
        return sha256Hex(utf8.getBytes(StandardCharsets.UTF_8));
    }

    public static String toHex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) sb.append(String.format("%02x", b & 0xff));
        return sb.toString();
    }

    public static boolean constantTimeEquals(String a, String b) {
        if (a == null || b == null || a.length() != b.length()) return false;
        int diff = 0;
        for (int i = 0; i < a.length(); i++) {
            diff |= a.charAt(i) ^ b.charAt(i);
        }
        return diff == 0;
    }

    public static String randomNonceBase64() {
        byte[] b = new byte[16];
        RNG.nextBytes(b);
        return Base64.getEncoder().encodeToString(b);
    }

    public static String canonicalV2String(
            String method, String pathWithQuery, String ts, String channel, String enc, String nonce, byte[] body
    ) throws Exception {
        String m = method.toUpperCase().replace("\n", "");
        String p = pathWithQuery.replace("\n", "");
        String t = ts.trim().replace("\n", "");
        String c = (channel == null ? "" : channel.trim().toLowerCase()).replace("\n", "");
        String e = (enc == null ? "" : enc.trim()).replace("\n", "");
        String n = (nonce == null ? "" : nonce.trim()).replace("\n", "");
        String bodySha = sha256Hex(body == null ? new byte[0] : body);
        return "v2\n" + m + "\n" + p + "\n" + t + "\n" + c + "\n" + e + "\n" + n + "\n" + bodySha;
    }

    public static String signV2(
            KeySchedule schedule, String method, String pathWithQuery, String ts, String channel, String enc, String nonce, byte[] body
    ) throws Exception {
        String canonical = canonicalV2String(method, pathWithQuery, ts, channel, enc, nonce, body);
        return toHex(hmacSha256(schedule.kSig, canonical.getBytes(StandardCharsets.UTF_8)));
    }

    public static String macProof(KeySchedule schedule, String nonce, int statusCode, byte[] responseBody) throws Exception {
        String bodySha = sha256Hex(responseBody == null ? new byte[0] : responseBody);
        String msg = "proof|" + nonce + "|" + statusCode + "|" + bodySha;
        return toHex(hmacSha256(schedule.kMacProof, msg.getBytes(StandardCharsets.UTF_8)));
    }

    public static boolean verifyMacProof(KeySchedule schedule, String nonce, int statusCode, byte[] responseBody, String proofHeader) {
        if (proofHeader == null) return false;
        String clean = proofHeader.trim().toLowerCase();
        if (clean.length() != 64) return false;
        try {
            String expected = macProof(schedule, nonce, statusCode, responseBody);
            return constantTimeEquals(clean, expected);
        } catch (Exception e) {
            return false;
        }
    }

    public static String encryptBase64(String plaintextUtf8, KeySchedule schedule) throws Exception {
        byte[] nonce = new byte[NONCE_LEN];
        RNG.nextBytes(nonce);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(schedule.kEnc, "AES"), new GCMParameterSpec(TAG_BITS, nonce));
        byte[] ctAndTag = cipher.doFinal(plaintextUtf8.getBytes(StandardCharsets.UTF_8));
        byte[] combined = new byte[NONCE_LEN + ctAndTag.length];
        System.arraycopy(nonce, 0, combined, 0, NONCE_LEN);
        System.arraycopy(ctAndTag, 0, combined, NONCE_LEN, ctAndTag.length);
        return Base64.getEncoder().encodeToString(combined);
    }

    public static String decryptBase64(String base64Combined, KeySchedule schedule) throws Exception {
        byte[] combined = Base64.getDecoder().decode(base64Combined.trim());
        if (combined.length < NONCE_LEN + 16) throw new IllegalArgumentException("Ciphertext too short");
        byte[] nonce = Arrays.copyOfRange(combined, 0, NONCE_LEN);
        byte[] ctAndTag = Arrays.copyOfRange(combined, NONCE_LEN, combined.length);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(schedule.kEnc, "AES"), new GCMParameterSpec(TAG_BITS, nonce));
        return new String(cipher.doFinal(ctAndTag), StandardCharsets.UTF_8);
    }

    public static String bonjourInstanceName(String masterKeyBase64) throws Exception {
        KeySchedule schedule = new KeySchedule(masterKeyBase64);
        String full = toHex(hmacSha256(schedule.kSig, "bonjour-id".getBytes(StandardCharsets.UTF_8)));
        return "np-" + full.substring(0, 8);
    }

    public static String shownDigest(String riskTier, String humanizedSummary, String rawCommand) throws Exception {
        return shownDigest(riskTier, humanizedSummary, rawCommand, null);
    }

    public static String shownDigest(String riskTier, String humanizedSummary, String rawCommand, String diffPreview) throws Exception {
        String r = riskTier == null ? "" : riskTier;
        String s = humanizedSummary == null ? "" : humanizedSummary;
        String c = rawCommand == null ? "" : rawCommand;
        if (diffPreview != null && !diffPreview.isEmpty()) {
            return sha256Hex(r + "|" + s + "|" + c + "|" + diffPreview);
        }
        return sha256Hex(r + "|" + s + "|" + c);
    }
}
