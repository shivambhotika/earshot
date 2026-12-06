package com.nothingpilot.mobile;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import org.json.JSONObject;

/**
 * Self-contained 1-tap Android OTA updater.
 * - Fetches https://nothing-pilot.vercel.app/release.json (plain GET, no identifiers).
 * - Compares strictly by `apk.versionCode` via UpdateVersionPolicy.
 * - Verifies HTTPS GitHub host + exact SHA-256 before launching Android's native installer.
 */
public final class OtaUpdateManager {
    private static final String RELEASE_STABLE_URL = "https://nothing-pilot.vercel.app/release.json";
    private static final String RELEASE_BETA_URL = "https://nothing-pilot.vercel.app/release-beta.json";

    public static final class UpdateInfo {
        public final String versionName;
        public final int versionCode;
        public final String apkUrl;
        public final String sha256;

        public UpdateInfo(String versionName, int versionCode, String apkUrl, String sha256) {
            this.versionName = versionName;
            this.versionCode = versionCode;
            this.apkUrl = apkUrl;
            this.sha256 = sha256;
        }
    }

    public interface CheckCallback {
        void onUpdateAvailable(UpdateInfo info);
    }

    public interface InstallCallback {
        void onStatus(String message);
        void onError(String message);
    }

    public static void checkInBackground(Context ctx, CheckCallback callback) {
        int currentVC = MainActivity.resolveVersionCode(ctx);
        boolean useBeta = ctx.getSharedPreferences("nothing_pilot_prefs", Context.MODE_PRIVATE)
                .getBoolean("update_channel_beta", false);
        String[] manifestFiles = useBeta
                ? new String[] { "/release-beta.json", "/release.json" }
                : new String[] { "/release.json" };
        new Thread(() -> {
            UpdateInfo best = null;
            for (String manifestFile : manifestFiles) {
                for (String base : Brand.UPDATE_BASE_URLS) {
                    try {
                        HttpURLConnection conn = (HttpURLConnection) new URL(base + manifestFile).openConnection();
                        conn.setRequestMethod("GET");
                        conn.setConnectTimeout(6000);
                        conn.setReadTimeout(8000);
                        conn.setUseCaches(false);
                        if (conn.getResponseCode() != 200) continue;

                        BufferedReader br = new BufferedReader(new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8));
                        StringBuilder sb = new StringBuilder();
                        String line;
                        while ((line = br.readLine()) != null) sb.append(line);
                        br.close();

                        JSONObject json = new JSONObject(sb.toString());
                        if (!json.optBoolean("public", true)) break;
                        String apkUrl = json.optString("apkUrl", "");
                        JSONObject apk = json.optJSONObject("apk");
                        if (apk == null || apkUrl.isEmpty()) break;

                        int remoteVC = apk.optInt("versionCode", 0);
                        String remoteName = apk.optString("versionName", json.optString("version", ""));
                        String sha256 = apk.optString("sha256", "");
                        if (UpdateVersionPolicy.isUpdateAvailable(currentVC, remoteVC) && isAllowedHost(apkUrl) && !sha256.isEmpty()) {
                            if (best == null || remoteVC > best.versionCode) {
                                best = new UpdateInfo(remoteName, remoteVC, apkUrl, sha256);
                            }
                        }
                        break;
                    } catch (Exception ignored) {}
                }
            }
            if (best != null) {
                callback.onUpdateAvailable(best);
            }
        }, "EarshotOtaCheck").start();
    }

    public static void downloadAndInstall(Context ctx, UpdateInfo info, InstallCallback cb) {
        new Thread(() -> {
            File otaDir = new File(ctx.getCacheDir(), "ota");
            File dst = new File(otaDir, "update.apk");
            try {
                if (!isAllowedHost(info.apkUrl)) {
                    cb.onError("Blocked: disallowed download host");
                    return;
                }
                cb.onStatus("DOWNLOADING v" + info.versionName + "...");
                if (!otaDir.exists()) otaDir.mkdirs();

                HttpURLConnection conn = (HttpURLConnection) new URL(info.apkUrl).openConnection();
                conn.setInstanceFollowRedirects(true);
                conn.setConnectTimeout(10_000);
                conn.setReadTimeout(30_000);
                if (conn.getResponseCode() != 200) {
                    cb.onError("Download failed (" + conn.getResponseCode() + ")");
                    return;
                }

                MessageDigest md = MessageDigest.getInstance("SHA-256");
                try (InputStream is = conn.getInputStream(); FileOutputStream fos = new FileOutputStream(dst)) {
                    byte[] buf = new byte[8192];
                    int n;
                    while ((n = is.read(buf)) > 0) {
                        fos.write(buf, 0, n);
                        md.update(buf, 0, n);
                    }
                }

                StringBuilder hex = new StringBuilder();
                for (byte b : md.digest()) hex.append(String.format("%02x", b & 0xff));
                if (!hex.toString().equalsIgnoreCase(info.sha256.trim())) {
                    dst.delete();
                    cb.onError("Checksum mismatch — aborted");
                    return;
                }

                cb.onStatus("OPENING INSTALLER...");
                Uri uri = ApkFileProvider.uriForUpdateApk();
                Intent install = new Intent(Intent.ACTION_VIEW);
                install.setDataAndType(uri, "application/vnd.android.package-archive");
                install.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
                ctx.startActivity(install);
            } catch (Exception e) {
                if (dst.exists()) dst.delete();
                cb.onError("Update failed: " + e.getMessage());
            }
        }, "PilotOtaInstall").start();
    }

    public static boolean isAllowedHost(String urlStr) {
        try {
            URL u = new URL(urlStr);
            if (!"https".equalsIgnoreCase(u.getProtocol())) return false;
            String host = u.getHost() == null ? "" : u.getHost().toLowerCase();
            return "github.com".equals(host) || "objects.githubusercontent.com".equals(host)
                    || host.endsWith(".githubusercontent.com");
        } catch (Exception e) {
            return false;
        }
    }
}
