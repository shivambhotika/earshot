package com.nothingpilot.mobile;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.IBinder;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Foreground service keeping Nothing Pilot connected when the Android phone is locked.
 * Polls `/v1/state` every 5s using per-request HMAC-SHA256 and posts high-priority notifications.
 */
public class PilotWatcherService extends Service {
    public static final String CHANNEL_WATCH = "pilot_watch";
    public static final String CHANNEL_ALERTS = "pilot_alerts";
    private static final int FOREGROUND_ID = 1001;

    private ScheduledExecutorService scheduler;
    private final Set<String> notifiedIds = new HashSet<>();
    private long lastTs = 0;
    private long backoffUntilMs = 0;

    @Override
    public void onCreate() {
        super.onCreate();
        createChannels();
        Intent openIntent = new Intent(this, MainActivity.class);
        PendingIntent openPi = PendingIntent.getActivity(this, 0, openIntent, PendingIntent.FLAG_IMMUTABLE);

        Notification persistent = new Notification.Builder(this, CHANNEL_WATCH)
                .setContentTitle("Nothing Pilot")
                .setContentText("Pilot is watching your agents")
                .setSmallIcon(android.R.drawable.stat_sys_headset)
                .setContentIntent(openPi)
                .setOngoing(true)
                .build();
        startForeground(FOREGROUND_ID, persistent);

        scheduler = Executors.newSingleThreadScheduledExecutor();
        scheduler.scheduleAtFixedRate(this::pollOnce, 1, 5, TimeUnit.SECONDS);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (scheduler != null) scheduler.shutdownNow();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void pollOnce() {
        if (System.currentTimeMillis() < backoffUntilMs) return;
        SharedPreferences prefs = getSharedPreferences("nothing_pilot_prefs", MODE_PRIVATE);
        String host = prefs.getString("mac_host", "");
        String key = prefs.getString("pairing_key", "");
        if (host.isEmpty() || key.isEmpty()) return;

        try {
            String base = host.startsWith("http") ? host : "http://" + host;
            if (base.endsWith("/mobile")) base = base.substring(0, base.length() - 7);
            String path = "/v1/state";
            long ts = System.currentTimeMillis() / 1000L;
            if (ts <= lastTs) ts = lastTs + 1;
            lastTs = ts;
            String tsStr = String.valueOf(ts);
            String sig = hmacSha256Hex(key, "GET" + path + tsStr);

            HttpURLConnection conn = (HttpURLConnection) new URL(base + path).openConnection();
            conn.setRequestMethod("GET");
            conn.setConnectTimeout(3000);
            conn.setReadTimeout(3000);
            conn.setRequestProperty("X-Pilot-Ts", tsStr);
            conn.setRequestProperty("X-Pilot-Sig", sig);
            conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(this));

            int code = conn.getResponseCode();
            if (code == 401) {
                // Stop polling immediately so we never trigger IP rate-limiting after NEW CODE rotation
                prefs.edit().remove("pairing_key").apply();
                postUnpairedNotification();
                if (scheduler != null) scheduler.shutdownNow();
                stopSelf();
                return;
            }
            if (code == 429) {
                backoffUntilMs = System.currentTimeMillis() + 60_000L;
                return;
            }
            if (code != 200) return;
            BufferedReader br = new BufferedReader(new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = br.readLine()) != null) sb.append(line);
            br.close();

            JSONObject json = new JSONObject(sb.toString());
            JSONArray approvals = json.optJSONArray("pendingApprovals");
            if (approvals == null) return;

            for (int i = 0; i < approvals.length(); i++) {
                JSONObject item = approvals.getJSONObject(i);
                String id = item.optString("id");
                if (id.isEmpty() || notifiedIds.contains(id)) continue;
                notifiedIds.add(id);
                postApprovalNotification(item);
            }
        } catch (Exception ignored) {
            // Network unavailable or Mac asleep — retry on next 5s tick
        }
    }

    private void postUnpairedNotification() {
        Intent openIntent = new Intent(this, MainActivity.class);
        openIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent openPi = PendingIntent.getActivity(this, 1002, openIntent, PendingIntent.FLAG_IMMUTABLE);

        Notification notif = new Notification.Builder(this, CHANNEL_WATCH)
                .setContentTitle("Pilot was unpaired")
                .setContentText("Open Pilot and scan the new code on your Mac.")
                .setSmallIcon(android.R.drawable.stat_sys_headset)
                .setContentIntent(openPi)
                .setAutoCancel(true)
                .build();
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm != null) nm.notify(1002, notif);
    }

    private void postApprovalNotification(JSONObject item) {
        String id = item.optString("id");
        String agent = item.optString("agentName", "Agent");
        String repo = item.optString("repoName", "workspace");
        String summary = item.optString("humanizedSummary", "Needs approval");
        String risk = item.optString("riskTier", "standard").toLowerCase();
        int notifId = Math.abs(id.hashCode()) + 2000;

        Intent openIntent = new Intent(this, MainActivity.class);
        openIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent openPi = PendingIntent.getActivity(this, notifId, openIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);

        Notification.Builder builder = new Notification.Builder(this, CHANNEL_ALERTS)
                .setContentTitle(agent + " · " + repo + " [" + risk.toUpperCase() + "]")
                .setContentText(summary)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentIntent(openPi)
                .setAutoCancel(true);

        // Safe & Standard get direct Approve / Deny notification actions; Elevated & Critical open the app instead.
        if ("safe".equals(risk) || "standard".equals(risk)) {
            Intent allowIntent = new Intent(this, ApprovalActionReceiver.class);
            allowIntent.putExtra("approval_id", id);
            allowIntent.putExtra("resolution", "allow");
            allowIntent.putExtra("notif_id", notifId);
            PendingIntent allowPi = PendingIntent.getBroadcast(this, notifId + 1, allowIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);

            Intent denyIntent = new Intent(this, ApprovalActionReceiver.class);
            denyIntent.putExtra("approval_id", id);
            denyIntent.putExtra("resolution", "deny");
            denyIntent.putExtra("notif_id", notifId);
            PendingIntent denyPi = PendingIntent.getBroadcast(this, notifId + 2, denyIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);

            builder.addAction(new Notification.Action.Builder(null, "APPROVE", allowPi).build());
            builder.addAction(new Notification.Action.Builder(null, "DENY", denyPi).build());
        }

        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm != null) nm.notify(notifId, builder.build());
    }

    private void createChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm == null) return;
            NotificationChannel watch = new NotificationChannel(CHANNEL_WATCH, "Pilot Background Link", NotificationManager.IMPORTANCE_LOW);
            NotificationChannel alerts = new NotificationChannel(CHANNEL_ALERTS, "Agent Approvals", NotificationManager.IMPORTANCE_HIGH);
            nm.createNotificationChannel(watch);
            nm.createNotificationChannel(alerts);
        }
    }

    public static String hmacSha256Hex(String key, String message) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        byte[] raw = mac.doFinal(message.getBytes(StandardCharsets.UTF_8));
        StringBuilder sb = new StringBuilder(raw.length * 2);
        for (byte b : raw) sb.append(String.format("%02x", b & 0xff));
        return sb.toString();
    }
}
