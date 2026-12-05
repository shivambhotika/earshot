package com.nothingpilot.mobile;

import android.app.NotificationManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * Handles Approve / Deny actions from Android notifications & Home-Screen Widget,
 * plus Snooze from the Widget, always binding `X-Pilot-Channel` into the HMAC-SHA256 signature.
 */
public class ApprovalActionReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String actionType = intent.getStringExtra("action_type");
        if (actionType == null) actionType = "decide";
        String channel = intent.getStringExtra("channel");
        if (channel == null || channel.isEmpty()) channel = WidgetAndChannelPolicy.CHANNEL_NOTIFICATION;

        SharedPreferences prefs = context.getSharedPreferences("nothing_pilot_prefs", Context.MODE_PRIVATE);
        String host = prefs.getString("mac_host", "");
        String masterKey = KeystoreSecretStore.getSecret(context, "pairing_key");
        String deviceKey = KeystoreSecretStore.getSecret(context, "device_key");
        String deviceId = prefs.getString("device_id", "");
        String key = (deviceKey != null && !deviceKey.isEmpty() && deviceId != null && !deviceId.isEmpty())
                ? deviceKey : masterKey;
        if (host.isEmpty() || key.isEmpty()) return;

        if ("snooze".equals(actionType)) {
            int mins = intent.getIntExtra("snooze_minutes", 30);
            final String ch = channel;
            final String devId = deviceId;
            new Thread(() -> {
                sendSignedPost(context, host, key, devId, "/v1/snooze", "{\"minutes\":" + mins + "}", ch);
                prefs.edit().putInt("cache_snooze_mins", mins).apply();
                PilotWidgetProvider.refreshAll(context);
                PilotTileService.requestRefresh(context);
            }).start();
            return;
        }

        String id = intent.getStringExtra("approval_id");
        String resolution = intent.getStringExtra("resolution");
        int notifId = intent.getIntExtra("notif_id", 0);
        if (id == null || resolution == null) return;

        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null && notifId != 0) nm.cancel(notifId);

        final String ch = channel;
        final String devId = deviceId;
        final String shownRisk = prefs.getString("cache_current_risk", "");
        final String shownSummary = prefs.getString("cache_current_summary", "");
        final String shownRawCmd = prefs.getString("cache_current_raw_cmd", "");
        final String shownDiff = prefs.getString("cache_current_diff", "");
        new Thread(() -> {
            String path = "/v1/approvals/" + id + "/decide";
            String shown = "";
            try { shown = BridgeCryptoV2.shownDigest(shownRisk, shownSummary, shownRawCmd, shownDiff); } catch (Exception ignored) {}
            String body = "{\"resolution\":\"" + resolution + "\",\"decidedBy\":\"android-" + ch + "\",\"shown\":\"" + shown + "\"}";
            sendSignedPost(context, host, key, devId, path, body, ch);
            PilotWidgetProvider.refreshAll(context);
            PilotTileService.requestRefresh(context);
        }).start();
    }

    private static void sendSignedPost(Context context, String host, String key, String deviceId, String path, String body, String channel) {
        try {
            String base = host.startsWith("http") ? host : "http://" + host;
            if (base.endsWith("/mobile")) base = base.substring(0, base.length() - 7);
            String ts = String.valueOf(System.currentTimeMillis() / 1000L);
            String nonce = BridgeCryptoV2.randomNonceBase64();
            BridgeCryptoV2.KeySchedule schedule = new BridgeCryptoV2.KeySchedule(key);
            String encBody = BridgeCryptoV2.encryptBase64(body, schedule);
            byte[] encBytes = encBody.getBytes(StandardCharsets.UTF_8);
            String sig = BridgeCryptoV2.signV2(schedule, "POST", path, ts, channel, "1", nonce, encBytes);

            HttpURLConnection conn = (HttpURLConnection) new URL(base + path).openConnection();
            conn.setRequestMethod("POST");
            conn.setDoOutput(true);
            conn.setConnectTimeout(4000);
            conn.setReadTimeout(4000);
            conn.setRequestProperty("Content-Type", "text/plain");
            conn.setRequestProperty("X-Pilot-Proto", "2");
            conn.setRequestProperty("X-Pilot-Enc", "1");
            conn.setRequestProperty("X-Pilot-Channel", channel);
            conn.setRequestProperty("X-Pilot-Nonce", nonce);
            conn.setRequestProperty("X-Pilot-Ts", ts);
            conn.setRequestProperty("X-Pilot-Sig", sig);
            if (deviceId != null && !deviceId.isEmpty()) {
                conn.setRequestProperty("X-Pilot-Device", deviceId);
            }
            conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(context));
            try (OutputStream os = conn.getOutputStream()) {
                os.write(encBytes);
            }
            conn.getResponseCode();
        } catch (Exception ignored) {}
    }
}
