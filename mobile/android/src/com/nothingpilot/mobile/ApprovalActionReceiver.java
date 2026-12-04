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
 * Handles Approve / Deny actions tapped directly from Android Lock-Screen notifications.
 */
public class ApprovalActionReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String id = intent.getStringExtra("approval_id");
        String resolution = intent.getStringExtra("resolution");
        int notifId = intent.getIntExtra("notif_id", 0);
        if (id == null || resolution == null) return;

        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null && notifId != 0) nm.cancel(notifId);

        SharedPreferences prefs = context.getSharedPreferences("nothing_pilot_prefs", Context.MODE_PRIVATE);
        String host = prefs.getString("mac_host", "");
        String key = prefs.getString("pairing_key", "");
        if (host.isEmpty() || key.isEmpty()) return;

        new Thread(() -> {
            try {
                String base = host.startsWith("http") ? host : "http://" + host;
                if (base.endsWith("/mobile")) base = base.substring(0, base.length() - 7);
                String path = "/v1/approvals/" + id + "/decide";
                String body = "{\"resolution\":\"" + resolution + "\",\"decidedBy\":\"android-notif\"}";
                String ts = String.valueOf(System.currentTimeMillis() / 1000L);
                String sig = PilotWatcherService.hmacSha256Hex(key, "POST" + path + ts + body);

                HttpURLConnection conn = (HttpURLConnection) new URL(base + path).openConnection();
                conn.setRequestMethod("POST");
                conn.setDoOutput(true);
                conn.setConnectTimeout(4000);
                conn.setReadTimeout(4000);
                conn.setRequestProperty("Content-Type", "application/json");
                conn.setRequestProperty("X-Pilot-Ts", ts);
                conn.setRequestProperty("X-Pilot-Sig", sig);
                conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(context));
                try (OutputStream os = conn.getOutputStream()) {
                    os.write(body.getBytes(StandardCharsets.UTF_8));
                }
                conn.getResponseCode();
            } catch (Exception ignored) {}
        }).start();
    }
}
