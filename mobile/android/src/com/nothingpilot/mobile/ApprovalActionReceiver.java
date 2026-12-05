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
        String key = prefs.getString("pairing_key", "");
        if (host.isEmpty() || key.isEmpty()) return;

        if ("snooze".equals(actionType)) {
            int mins = intent.getIntExtra("snooze_minutes", 30);
            final String ch = channel;
            new Thread(() -> {
                sendSignedPost(context, host, key, "/v1/snooze", "{\"minutes\":" + mins + "}", ch);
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
        new Thread(() -> {
            String path = "/v1/approvals/" + id + "/decide";
            String body = "{\"resolution\":\"" + resolution + "\",\"decidedBy\":\"android-" + ch + "\"}";
            sendSignedPost(context, host, key, path, body, ch);
            PilotWidgetProvider.refreshAll(context);
            PilotTileService.requestRefresh(context);
        }).start();
    }

    private static void sendSignedPost(Context context, String host, String key, String path, String body, String channel) {
        try {
            String base = host.startsWith("http") ? host : "http://" + host;
            if (base.endsWith("/mobile")) base = base.substring(0, base.length() - 7);
            String ts = String.valueOf(System.currentTimeMillis() / 1000L);
            // Encrypt-then-MAC: AES-256-GCM body + HMAC-SHA256 over ciphertext + X-Pilot-Channel
            String encBody = PilotCrypto.encryptBase64(body, key);
            String msg = WidgetAndChannelPolicy.channelHmacMessage("POST", path, ts, channel, encBody);
            String sig = PilotWatcherService.hmacSha256Hex(key, msg);

            HttpURLConnection conn = (HttpURLConnection) new URL(base + path).openConnection();
            conn.setRequestMethod("POST");
            conn.setDoOutput(true);
            conn.setConnectTimeout(4000);
            conn.setReadTimeout(4000);
            conn.setRequestProperty("Content-Type", "text/plain");
            conn.setRequestProperty("X-Pilot-Enc", "1");
            conn.setRequestProperty("X-Pilot-Ts", ts);
            conn.setRequestProperty("X-Pilot-Sig", sig);
            conn.setRequestProperty("X-Pilot-Channel", channel);
            conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(context));
            try (OutputStream os = conn.getOutputStream()) {
                os.write(encBody.getBytes(StandardCharsets.UTF_8));
            }
            conn.getResponseCode();
        } catch (Exception ignored) {}
    }
}
