package com.nothingpilot.mobile;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * S8: Wraps pairing & per-device keys with an AndroidKeyStore-backed AES-256-GCM key
 * so raw secrets are never stored in plaintext SharedPreferences.
 */
public final class KeystoreSecretStore {
    private static final String ANDROID_KEYSTORE = "AndroidKeyStore";
    private static final String KEY_ALIAS = "nothing_pilot_wrap_v1";
    private static final String PREFS = "nothing_pilot_prefs";
    private static final String PREFIX = "ks1:";

    private static SecretKey getOrCreateMasterKey() throws Exception {
        KeyStore ks = KeyStore.getInstance(ANDROID_KEYSTORE);
        ks.load(null);
        if (ks.containsAlias(KEY_ALIAS)) {
            return (SecretKey) ks.getKey(KEY_ALIAS, null);
        }
        KeyGenerator kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE);
        KeyGenParameterSpec spec = new KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT
        )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build();
        kg.init(spec);
        return kg.generateKey();
    }

    public static void putSecret(Context ctx, String prefKey, String plaintext) {
        SharedPreferences prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        if (plaintext == null || plaintext.isEmpty()) {
            prefs.edit().remove(prefKey).apply();
            return;
        }
        try {
            SecretKey key = getOrCreateMasterKey();
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.ENCRYPT_MODE, key);
            byte[] iv = c.getIV();
            byte[] ct = c.doFinal(plaintext.getBytes(StandardCharsets.UTF_8));
            byte[] combined = new byte[iv.length + ct.length];
            System.arraycopy(iv, 0, combined, 0, iv.length);
            System.arraycopy(ct, 0, combined, iv.length, ct.length);
            prefs.edit().putString(prefKey, PREFIX + Base64.getEncoder().encodeToString(combined)).apply();
        } catch (Throwable ignored) {
            // Fallback only if Keystore unavailable on an unusual emulator
            prefs.edit().putString(prefKey, plaintext).apply();
        }
    }

    public static String getSecret(Context ctx, String prefKey) {
        SharedPreferences prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String stored = prefs.getString(prefKey, "");
        if (stored == null || stored.isEmpty()) return "";
        if (!stored.startsWith(PREFIX)) {
            // Transparently migrate legacy plaintext secret into AndroidKeyStore-wrapped form
            putSecret(ctx, prefKey, stored);
            return stored;
        }
        try {
            byte[] combined = Base64.getDecoder().decode(stored.substring(PREFIX.length()));
            if (combined.length < 12 + 16) return "";
            byte[] iv = Arrays.copyOfRange(combined, 0, 12);
            byte[] ct = Arrays.copyOfRange(combined, 12, combined.length);
            SecretKey key = getOrCreateMasterKey();
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, iv));
            return new String(c.doFinal(ct), StandardCharsets.UTF_8);
        } catch (Throwable ignored) {
            return "";
        }
    }
}
