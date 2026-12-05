package com.nothingpilot.mobile;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.os.Build;
import android.os.IBinder;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Foreground service keeping Nothing Pilot connected when the Android phone is locked.
 * Uses instant local long-poll (`GET /v1/wait?since=<rev>`) with per-request HMAC-SHA256
 * and posts Wear OS-friendly per-tier notifications.
 */
public class PilotWatcherService extends Service {
    public static final String CHANNEL_WATCH = "pilot_watch";
    private static final int FOREGROUND_ID = 1001;
    // Battery-friendly offline backoff up to 60s when away from Mac
    private static final int[] NETWORK_BACKOFF_MS = new int[]{2000, 5000, 15000, 30000, 60000};
    private static final long DISCOVERY_MIN_INTERVAL_MS = 60_000L;

    private volatile boolean running = false;
    private volatile boolean networkChangedFlag = false;
    private long lastDiscoveryAtMs = 0L;
    private Thread workerThread;
    private GlyphController glyphController;
    private ConnectivityManager.NetworkCallback networkCallback;
    private Boolean lastReportedPhonePlaying = null;
    private final Set<String> notifiedIds = new HashSet<>();
    private long lastTs = 0;
    private long lastRevision = 0;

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

        glyphController = new GlyphController(this);
        registerNetworkCallback();
        running = true;
        workerThread = new Thread(this::waitLoop, "PilotWaitLoop");
        workerThread.start();
    }

    private void registerNetworkCallback() {
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return;
            networkCallback = new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network network) {
                    networkChangedFlag = true;
                }
            };
            cm.registerDefaultNetworkCallback(networkCallback);
        } catch (Throwable ignored) {}
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onTimeout(int startId, int fgsType) {
        postPausedNotification();
        running = false;
        stopSelf();
    }

    @Override
    public void onDestroy() {
        running = false;
        if (workerThread != null) workerThread.interrupt();
        if (glyphController != null) glyphController.release();
        if (networkCallback != null) {
            try {
                ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
                if (cm != null) cm.unregisterNetworkCallback(networkCallback);
            } catch (Throwable ignored) {}
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void waitLoop() {
        int backoffIdx = 0;
        int consecutiveFailures = 0;
        while (running) {
            SharedPreferences prefs = getSharedPreferences("nothing_pilot_prefs", MODE_PRIVATE);
            String host = prefs.getString("mac_host", "");
            String fallbackHost = prefs.getString("fallback_host", "");
            String masterKey = KeystoreSecretStore.getSecret(this, "pairing_key");
            String deviceKey = KeystoreSecretStore.getSecret(this, "device_key");
            String deviceId = prefs.getString("device_id", "");
            String activeKey = (deviceKey != null && !deviceKey.isEmpty() && deviceId != null && !deviceId.isEmpty())
                    ? deviceKey : masterKey;
            boolean macSupportsV2 = prefs.getBoolean("mac_supports_v2", false);
            if (host.isEmpty() || activeKey.isEmpty()) {
                sleepQuietly(3000);
                continue;
            }

            // If Wi-Fi switched or Hotspot changed, immediately reset backoff and allow immediate rediscovery
            if (networkChangedFlag) {
                networkChangedFlag = false;
                backoffIdx = 0;
                lastDiscoveryAtMs = 0L;
            }

            try {
                String base = host.startsWith("http") ? host : "http://" + host;
                if (base.endsWith("/mobile")) base = base.substring(0, base.length() - 7);
                String fullTarget = "/v1/wait?since=" + lastRevision;
                long ts = System.currentTimeMillis() / 1000L;
                if (ts <= lastTs) ts = lastTs + 1;
                lastTs = ts;
                String tsStr = String.valueOf(ts);
                String nonce = BridgeCryptoV2.randomNonceBase64();
                BridgeCryptoV2.KeySchedule schedule = new BridgeCryptoV2.KeySchedule(activeKey);
                String sig = BridgeCryptoV2.signV2(schedule, "GET", fullTarget, tsStr, "app", "1", nonce, new byte[0]);

                HttpURLConnection conn = (HttpURLConnection) new URL(base + fullTarget).openConnection();
                conn.setRequestMethod("GET");
                conn.setConnectTimeout(4000);
                conn.setReadTimeout(30_000);
                conn.setRequestProperty("X-Pilot-Proto", "2");
                conn.setRequestProperty("X-Pilot-Enc", "1");
                conn.setRequestProperty("X-Pilot-Channel", "app");
                conn.setRequestProperty("X-Pilot-Nonce", nonce);
                conn.setRequestProperty("X-Pilot-Ts", tsStr);
                conn.setRequestProperty("X-Pilot-Sig", sig);
                if (deviceId != null && !deviceId.isEmpty() && deviceKey != null && !deviceKey.isEmpty()) {
                    conn.setRequestProperty("X-Pilot-Device", deviceId);
                }
                conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(this));

                int code = conn.getResponseCode();
                if (code == 401) {
                    // Stop immediately so we never trigger IP rate-limiting after NEW CODE rotation
                    KeystoreSecretStore.putSecret(this, "pairing_key", "");
                    KeystoreSecretStore.putSecret(this, "device_key", "");
                    prefs.edit()
                            .remove("device_id")
                            .putBoolean("cache_online", false)
                            .putInt("cache_pending_count", 0)
                            .putString("cache_current_id", "")
                            .putString("cache_current_risk", "")
                            .putString("cache_current_summary", "")
                            .apply();
                    PilotWidgetProvider.refreshAll(this);
                    PilotTileService.requestRefresh(this);
                    if (glyphController != null) glyphController.setPendingApprovalsActive(false, null);
                    postUnpairedNotification();
                    running = false;
                    stopSelf();
                    return;
                }
                if (code == 429) {
                    sleepQuietly(60_000);
                    continue;
                }
                if (code == 204) {
                    // S1: 204 No Content MUST carry a valid X-Pilot-Proof over sha256("")!
                    String proof204 = conn.getHeaderField("X-Pilot-Proof");
                    if (!BridgeCryptoV2.verifyMacProof(schedule, nonce, 204, new byte[0], proof204)) {
                        throw new SecurityException("Unproven 204 response rejected (S1)");
                    }
                    if (!macSupportsV2) {
                        prefs.edit().putBoolean("mac_supports_v2", true).apply();
                    }
                    backoffIdx = 0;
                    consecutiveFailures = 0;
                    reportPhoneMediaIfChanged(base, activeKey, deviceId);
                    prefs.edit()
                            .putBoolean("cache_online", true)
                            .putLong("cache_updated_at", System.currentTimeMillis())
                            .apply();
                    continue;
                }
                if (code != 200) {
                    prefs.edit().putBoolean("cache_online", false).apply();
                    PilotWidgetProvider.refreshAll(this);
                    PilotTileService.requestRefresh(this);
                    sleepQuietly(NETWORK_BACKOFF_MS[Math.min(backoffIdx++, NETWORK_BACKOFF_MS.length - 1)]);
                    continue;
                }

                BufferedReader br = new BufferedReader(new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8));
                StringBuilder sb = new StringBuilder();
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
                br.close();

                byte[] wireBytes = sb.toString().getBytes(StandardCharsets.UTF_8);
                String proof200 = conn.getHeaderField("X-Pilot-Proof");
                // S1: Reject ANY 200 without a valid Mac proof!
                if (!BridgeCryptoV2.verifyMacProof(schedule, nonce, 200, wireBytes, proof200)) {
                    throw new SecurityException("Unproven 200 response rejected (S1)");
                }
                // S2: Refuse plaintext replies once Mac supports v2 (or always on v2 protocol)
                if (!"1".equals(conn.getHeaderField("X-Pilot-Enc"))) {
                    throw new SecurityException("Plaintext reply rejected (S2)");
                }
                if (!macSupportsV2) {
                    prefs.edit().putBoolean("mac_supports_v2", true).apply();
                }

                backoffIdx = 0;
                consecutiveFailures = 0;
                reportPhoneMediaIfChanged(base, activeKey, deviceId);

                String rawPayload = BridgeCryptoV2.decryptBase64(sb.toString(), schedule);
                JSONObject json = new JSONObject(rawPayload);

                // Part 2.6: Update Multi-Mac Registry with Mac's live display name & device credentials
                String macName = json.optString("macName", "");
                if (!macName.isEmpty()) {
                    prefs.edit().putString("cache_mac_name", macName).apply();
                    PairedMacPolicy.RegistryState reg = PairedMacPolicy.decode(KeystoreSecretStore.getSecret(this, "paired_macs_blob"));
                    PairedMacPolicy.MacEntry updatedEntry = new PairedMacPolicy.MacEntry(
                            PairedMacPolicy.macIdForKey(masterKey),
                            macName,
                            host,
                            masterKey,
                            prefs.getString("device_id", ""),
                            KeystoreSecretStore.getSecret(this, "device_key")
                    );
                    KeystoreSecretStore.putSecret(this, "paired_macs_blob", PairedMacPolicy.encode(PairedMacPolicy.upsert(reg, updatedEntry)));
                }

                // Part 4: Execute remote phone media command sent from Mac notch (playPause / next / previous)
                String mediaCmd = json.optString("pendingPhoneMediaCommand", "");
                if (!mediaCmd.isEmpty()) {
                    PilotMediaSessionListener.executeMediaCommand(this, mediaCmd);
                    lastReportedMediaSignature = "";
                    reportPhoneMediaIfChanged(base, activeKey, deviceId);
                }

                // S8 Step 2: Persist issued per-device key (AndroidKeyStore-wrapped) for subsequent requests
                JSONObject mig = json.optJSONObject("deviceMigration");
                if (mig != null) {
                    String newDevId = mig.optString("deviceID", "");
                    String newDevKey = mig.optString("deviceKeyBase64", "");
                    if (!newDevId.isEmpty() && !newDevKey.isEmpty()) {
                        KeystoreSecretStore.putSecret(this, "device_key", newDevKey);
                        prefs.edit().putString("device_id", newDevId).apply();
                    }
                }

                // Part 2.1: Persist Mac's advertised endpoints list for zero-scan failover
                JSONArray eps = json.optJSONArray("endpoints");
                if (eps != null) {
                    StringBuilder epList = new StringBuilder();
                    for (int i = 0; i < eps.length(); i++) {
                        JSONObject ep = eps.optJSONObject(i);
                        if (ep == null) continue;
                        String h = ep.optString("host", "");
                        if (!h.isEmpty()) {
                            if (epList.length() > 0) epList.append(',');
                            epList.append(h);
                        }
                    }
                    if (epList.length() > 0) {
                        prefs.edit().putString("known_endpoints", epList.toString()).apply();
                    }
                }
                if (json.has("revision")) {
                    lastRevision = json.optLong("revision", lastRevision);
                }
                JSONArray approvals = json.optJSONArray("pendingApprovals");
                JSONArray sessions = json.optJSONArray("sessions");
                JSONObject budsObj = json.optJSONObject("buds");
                int pendingCount = approvals != null ? approvals.length() : 0;
                int activeAgents = sessions != null ? sessions.length() : 0;
                String presence = json.optString("presenceState", "AT DESK");
                int snoozeMins = json.optInt("snoozeRemainingMinutes", 0);
                String budsLabel = "--";
                if (budsObj != null && budsObj.has("lowestBattery") && !budsObj.isNull("lowestBattery")) {
                    budsLabel = budsObj.optInt("lowestBattery") + "%";
                }
                JSONObject firstApproval = (approvals != null && pendingCount > 0) ? approvals.optJSONObject(0) : null;
                prefs.edit()
                        .putBoolean("cache_online", true)
                        .putLong("cache_updated_at", System.currentTimeMillis())
                        .putString("cache_presence", presence)
                        .putString("cache_buds_battery", budsLabel)
                        .putInt("cache_active_agents", activeAgents)
                        .putInt("cache_pending_count", pendingCount)
                        .putInt("cache_snooze_mins", snoozeMins)
                        .putString("cache_current_id", firstApproval != null ? firstApproval.optString("id", "") : "")
                        .putString("cache_current_risk", firstApproval != null ? firstApproval.optString("riskTier", "") : "")
                        .putString("cache_current_summary", firstApproval != null ? firstApproval.optString("humanizedSummary", "") : "")
                        .putString("cache_current_raw_cmd", firstApproval != null ? firstApproval.optString("rawCommand", "") : "")
                        .putString("cache_current_diff", firstApproval != null ? firstApproval.optString("diffPreview", "") : "")
                        .apply();
                PilotWidgetProvider.refreshAll(this);
                PilotTileService.requestRefresh(this);

                if (glyphController != null) {
                    final JSONObject flipTarget = firstApproval;
                    glyphController.setPendingApprovalsActive(pendingCount > 0, flipTarget == null ? null : () -> {
                        // Flip-to-Look: re-post heads-up notification only (NEVER approves, NEVER launches background activity)
                        postApprovalNotification(flipTarget);
                    });
                }

                if (approvals != null) {
                    for (int i = 0; i < approvals.length(); i++) {
                        JSONObject item = approvals.getJSONObject(i);
                        String id = item.optString("id");
                        if (id.isEmpty() || notifiedIds.contains(id)) continue;
                        notifiedIds.add(id);
                        postApprovalNotification(item);
                        if (glyphController != null) {
                            glyphController.triggerForRisk(item.optString("riskTier", "standard"));
                        }
                    }
                }
            } catch (Exception ignored) {
                if (!running) return;
                consecutiveFailures++;
                prefs.edit().putBoolean("cache_online", false).apply();
                PilotWidgetProvider.refreshAll(this);
                PilotTileService.requestRefresh(this);

                // Seamless Wi-Fi / Hotspot continuity: rate-limited to once per 60s (or immediate on network change)
                long nowMs = System.currentTimeMillis();
                if (consecutiveFailures >= 2 && (nowMs - lastDiscoveryAtMs) >= DISCOVERY_MIN_INTERVAL_MS) {
                    lastDiscoveryAtMs = nowMs;
                    String epRaw = prefs.getString("known_endpoints", "");
                    java.util.List<String> knownEps = epRaw.isEmpty()
                            ? java.util.Collections.emptyList()
                            : java.util.Arrays.asList(epRaw.split(","));
                    String discovered = MacDiscoveryHelper.discoverMacHost(
                            this, activeKey, masterKey, deviceId, host, fallbackHost, knownEps
                    );
                    if (discovered != null && !discovered.isEmpty()) {
                        prefs.edit().putString("mac_host", discovered).apply();
                        Intent upd = new Intent(MacDiscoveryHelper.ACTION_MAC_HOST_UPDATED);
                        upd.setPackage(getPackageName());
                        sendBroadcast(upd);
                        backoffIdx = 0;
                        consecutiveFailures = 0;
                        lastRevision = 0;
                        continue;
                    }
                }
                sleepQuietly(NETWORK_BACKOFF_MS[Math.min(backoffIdx++, NETWORK_BACKOFF_MS.length - 1)]);
            }
        }
    }

    private String lastReportedMediaSignature = "";

    private void reportPhoneMediaIfChanged(String baseUrl, String activeKey, String deviceId) {
        try {
            PilotMediaSessionListener.MediaSnapshot snap = PilotMediaSessionListener.readCurrentMedia(this);
            String sigKey = snap.isPlaying + "|" + snap.title + "|" + snap.artist + "|" + snap.app;
            if (sigKey.equals(lastReportedMediaSignature)) return;
            lastReportedMediaSignature = sigKey;

            String path = "/v1/phone/media";
            JSONObject obj = new JSONObject();
            obj.put("isPlaying", snap.isPlaying);
            obj.put("title", snap.title);
            obj.put("artist", snap.artist);
            obj.put("app", snap.app);
            String plainBody = obj.toString();
            BridgeCryptoV2.KeySchedule schedule = new BridgeCryptoV2.KeySchedule(activeKey);
            String body = BridgeCryptoV2.encryptBase64(plainBody, schedule);
            byte[] bodyBytes = body.getBytes(StandardCharsets.UTF_8);
            String ts = String.valueOf(System.currentTimeMillis() / 1000L);
            String nonce = BridgeCryptoV2.randomNonceBase64();
            String sig = BridgeCryptoV2.signV2(schedule, "POST", path, ts, "app", "1", nonce, bodyBytes);

            HttpURLConnection conn = (HttpURLConnection) new URL(baseUrl + path).openConnection();
            conn.setRequestMethod("POST");
            conn.setDoOutput(true);
            conn.setConnectTimeout(2500);
            conn.setReadTimeout(2500);
            conn.setRequestProperty("Content-Type", "text/plain");
            conn.setRequestProperty("X-Pilot-Proto", "2");
            conn.setRequestProperty("X-Pilot-Enc", "1");
            conn.setRequestProperty("X-Pilot-Channel", "app");
            conn.setRequestProperty("X-Pilot-Nonce", nonce);
            conn.setRequestProperty("X-Pilot-Ts", ts);
            conn.setRequestProperty("X-Pilot-Sig", sig);
            if (deviceId != null && !deviceId.isEmpty()) {
                conn.setRequestProperty("X-Pilot-Device", deviceId);
            }
            conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(this));
            try (OutputStream os = conn.getOutputStream()) {
                os.write(bodyBytes);
            }
            conn.getResponseCode();
            conn.disconnect();
        } catch (Throwable ignored) {}
    }

    private void sleepQuietly(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException ignored) {
            Thread.currentThread().interrupt();
        }
    }

    private void postPausedNotification() {
        Intent openIntent = new Intent(this, MainActivity.class);
        openIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent openPi = PendingIntent.getActivity(this, 1003, openIntent, PendingIntent.FLAG_IMMUTABLE);

        Notification notif = new Notification.Builder(this, CHANNEL_WATCH)
                .setContentTitle("Nothing Pilot")
                .setContentText("Pilot paused phone alerts. Open Pilot to resume.")
                .setSmallIcon(android.R.drawable.stat_sys_headset)
                .setContentIntent(openPi)
                .setAutoCancel(true)
                .build();
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm != null) nm.notify(1003, notif);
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
        String channel = NotificationPolicy.channelForRisk(risk);
        int notifId = Math.abs(id.hashCode()) + 2000;

        Intent openIntent = new Intent(this, MainActivity.class);
        openIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent openPi = PendingIntent.getActivity(this, notifId, openIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);

        SharedPreferences prefs = getSharedPreferences("nothing_pilot_prefs", MODE_PRIVATE);
        String macName = prefs.getString("cache_mac_name", "");
        int macCount = PairedMacPolicy.decode(KeystoreSecretStore.getSecret(this, "paired_macs_blob")).macs.size();
        String title = PairedMacPolicy.formatNotificationTitle(agent, repo, risk.toUpperCase(), macName, macCount);

        Notification.Builder builder = new Notification.Builder(this, channel)
                .setContentTitle(title)
                .setContentText(NotificationPolicy.formatBody(summary, risk))
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setLocalOnly(false)
                .setContentIntent(openPi)
                .setAutoCancel(true);

        Intent denyIntent = new Intent(this, ApprovalActionReceiver.class);
        denyIntent.putExtra("approval_id", id);
        denyIntent.putExtra("resolution", "deny");
        denyIntent.putExtra("notif_id", notifId);
        PendingIntent denyPi = PendingIntent.getBroadcast(this, notifId + 2, denyIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);

        if (NotificationPolicy.allowsDirectApproveAction(risk)) {
            Intent allowIntent = new Intent(this, ApprovalActionReceiver.class);
            allowIntent.putExtra("approval_id", id);
            allowIntent.putExtra("resolution", "allow");
            allowIntent.putExtra("notif_id", notifId);
            PendingIntent allowPi = PendingIntent.getBroadcast(this, notifId + 1, allowIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);

            builder.addAction(new Notification.Action.Builder(null, "APPROVE", allowPi).build());
            builder.addAction(new Notification.Action.Builder(null, "DENY", denyPi).build());
        } else {
            // Elevated & Critical: NEVER expose Approve on notification/watch — Deny + Open only!
            builder.addAction(new Notification.Action.Builder(null, "DENY", denyPi).build());
            builder.addAction(new Notification.Action.Builder(null, "OPEN", openPi).build());
        }

        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm != null) nm.notify(notifId, builder.build());
    }

    private void createChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm == null) return;
            NotificationChannel watch = new NotificationChannel(CHANNEL_WATCH, "Pilot Background Link", NotificationManager.IMPORTANCE_LOW);
            NotificationChannel safe = new NotificationChannel(NotificationPolicy.CHANNEL_SAFE, "Safe Approvals", NotificationManager.IMPORTANCE_DEFAULT);
            safe.setVibrationPattern(NotificationPolicy.VIBRATE_SAFE);
            NotificationChannel standard = new NotificationChannel(NotificationPolicy.CHANNEL_STANDARD, "Standard Approvals", NotificationManager.IMPORTANCE_HIGH);
            standard.setVibrationPattern(NotificationPolicy.VIBRATE_STANDARD);
            NotificationChannel risky = new NotificationChannel(NotificationPolicy.CHANNEL_RISKY, "Elevated & Critical Approvals", NotificationManager.IMPORTANCE_HIGH);
            risky.setVibrationPattern(NotificationPolicy.VIBRATE_RISKY);
            NotificationChannel done = new NotificationChannel(NotificationPolicy.CHANNEL_DONE, "Completed Agents", NotificationManager.IMPORTANCE_LOW);
            done.setVibrationPattern(NotificationPolicy.VIBRATE_DONE);

            nm.createNotificationChannel(watch);
            nm.createNotificationChannel(safe);
            nm.createNotificationChannel(standard);
            nm.createNotificationChannel(risky);
            nm.createNotificationChannel(done);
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
