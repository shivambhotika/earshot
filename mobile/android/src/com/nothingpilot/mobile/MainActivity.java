package com.nothingpilot.mobile;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.speech.tts.TextToSpeech;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.Locale;
import org.json.JSONObject;

/**
 * Nothing Pilot — Native Android AFK Companion
 * OLED Black (#000000), connects directly to Mac AgentBridge (:47321/mobile),
 * supports Chrome intent:// extras + nothingpilot://pair deep links,
 * shows a dedicated first-launch pairing screen when opened without a saved key,
 * and exposes native Android TextToSpeech + PackageManager version to the WebView.
 */
public class MainActivity extends Activity implements TextToSpeech.OnInitListener {
    private static final String PREFS = "nothing_pilot_prefs";
    private static final String KEY_HOST = "mac_host";
    private static final String KEY_PAIRING = "pairing_key";

    private WebView webView;
    private LinearLayout otaBanner;
    private TextView otaLabel;
    private Button otaInstallBtn;
    private OtaUpdateManager.UpdateInfo pendingOta;
    private BroadcastReceiver hostUpdatedReceiver;
    private TextToSpeech tts;
    private boolean ttsReady = false;

    public static String resolveVersionName(Context ctx) {
        try {
            PackageInfo info = ctx.getPackageManager().getPackageInfo(ctx.getPackageName(), 0);
            if (info.versionName != null && !info.versionName.isEmpty()) {
                return info.versionName;
            }
        } catch (Exception ignored) {}
        return Brand.APP_VERSION;
    }

    public static int resolveVersionCode(Context ctx) {
        try {
            PackageInfo info = ctx.getPackageManager().getPackageInfo(ctx.getPackageName(), 0);
            if (Build.VERSION.SDK_INT >= 28) {
                return (int) info.getLongVersionCode();
            }
            return info.versionCode;
        } catch (Exception ignored) {}
        return Brand.APP_VERSION_CODE;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        getWindow().setStatusBarColor(Color.BLACK);
        getWindow().setNavigationBarColor(Color.BLACK);

        tts = new TextToSpeech(this, this);

        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        applyPairingFromIntent(getIntent(), prefs);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.BLACK);

        // Native 1-tap OTA Update Banner (hidden until release.json reports a newer versionCode)
        otaBanner = new LinearLayout(this);
        otaBanner.setOrientation(LinearLayout.HORIZONTAL);
        otaBanner.setGravity(Gravity.CENTER_VERTICAL);
        otaBanner.setBackgroundColor(Color.parseColor("#141414"));
        otaBanner.setPadding(28, 18, 20, 18);
        otaBanner.setVisibility(View.GONE);

        otaLabel = new TextView(this);
        otaLabel.setTextColor(Color.WHITE);
        otaLabel.setTextSize(11f);
        otaLabel.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        otaBanner.addView(otaLabel, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        otaInstallBtn = new Button(this);
        otaInstallBtn.setText("UPDATE");
        otaInstallBtn.setTextColor(Color.WHITE);
        otaInstallBtn.setTextSize(10f);
        otaInstallBtn.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        otaInstallBtn.setBackgroundColor(Color.parseColor("#D71921"));
        otaInstallBtn.setPadding(24, 8, 24, 8);
        otaInstallBtn.setOnClickListener(v -> triggerOtaInstall());
        otaBanner.addView(otaInstallBtn, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        root.addView(otaBanner, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        webView = new WebView(this);
        webView.setBackgroundColor(Color.BLACK);
        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        webView.setWebViewClient(new WebViewClient());
        webView.addJavascriptInterface(new PilotBridge(), "AndroidPilot");

        root.addView(webView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);

        routeCurrentState(prefs);
        checkOtaInBackground();
        hostUpdatedReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                SharedPreferences p = getSharedPreferences(PREFS, MODE_PRIVATE);
                routeCurrentState(p);
            }
        };
        IntentFilter filter = new IntentFilter(MacDiscoveryHelper.ACTION_MAC_HOST_UPDATED);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(hostUpdatedReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(hostUpdatedReceiver, filter);
        }
    }

    private void checkOtaInBackground() {
        OtaUpdateManager.checkInBackground(this, info -> runOnUiThread(() -> {
            pendingOta = info;
            otaLabel.setText("UPDATE v" + info.versionName + " AVAILABLE");
            otaInstallBtn.setEnabled(true);
            otaInstallBtn.setText("UPDATE");
            otaBanner.setVisibility(View.VISIBLE);
        }));
    }

    private void triggerOtaInstall() {
        if (pendingOta == null) return;
        otaInstallBtn.setEnabled(false);
        OtaUpdateManager.downloadAndInstall(this, pendingOta, new OtaUpdateManager.InstallCallback() {
            @Override
            public void onStatus(String message) {
                runOnUiThread(() -> otaLabel.setText(message));
            }

            @Override
            public void onError(String message) {
                runOnUiThread(() -> {
                    otaLabel.setText(message);
                    otaInstallBtn.setEnabled(true);
                    otaInstallBtn.setText("RETRY");
                });
            }
        });
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        if (applyPairingFromIntent(intent, prefs)) {
            routeCurrentState(prefs);
        }
    }

    private void routeCurrentState(SharedPreferences prefs) {
        String host = prefs.getString(KEY_HOST, "");
        String key = KeystoreSecretStore.getSecret(this, KEY_PAIRING);
        if (host.isEmpty() || key.isEmpty()) {
            showFirstLaunchPairScreen();
            return;
        }
        maybeStartWatcher(prefs);
        loadHost(host, key);
    }

    private static final String LEGACY_LINK_ERROR =
            "This pairing link is from an older version. Scan the new code on your Mac.";

    private boolean applyPairingFromIntent(Intent intent, SharedPreferences prefs) {
        if (intent == null) return false;
        boolean changed = false;

        // 1. Preferred: Chrome intent:// string extras (one-time token, never a long-term key)
        String extraHost = intent.getStringExtra("pilot_host");
        String extraPort = intent.getStringExtra("pilot_port");
        String extraToken = intent.getStringExtra("pilot_token");
        String extraKey = intent.getStringExtra("pilot_key");
        String extraFallback = intent.getStringExtra("pilot_fallback");
        if (extraKey != null && !extraKey.isEmpty()) {
            showFirstLaunchPairScreen(LEGACY_LINK_ERROR);
            return false;
        }
        if (extraFallback != null && !extraFallback.isEmpty()) {
            prefs.edit().putString("fallback_host", extraFallback).apply();
            changed = true;
        }
        if (extraHost != null && !extraHost.isEmpty()) {
            String combined = extraHost.contains(":")
                    ? extraHost
                    : extraHost + ":" + ((extraPort != null && !extraPort.isEmpty()) ? extraPort : "47321");
            if (extraToken != null && !extraToken.isEmpty()) {
                claimOneTimeTokenAsync(combined, extraToken);
                return false;
            }
            prefs.edit().putString(KEY_HOST, combined).apply();
            changed = true;
        }

        // 2. Deep link: nothingpilot://pair or https://.../mobile#t=<token>&h=<host>&p=<port>&v=3
        Uri uri = intent.getData();
        if (uri != null) {
            String raw = uri.toString();
            if (PairingClaimV3.isLegacyKeyLink(raw)) {
                showFirstLaunchPairScreen(LEGACY_LINK_ERROR);
                return false;
            }
            String frag = uri.getFragment();
            String token = null;
            String h = uri.getQueryParameter("host");
            String p = uri.getQueryParameter("port");
            if (frag != null) {
                for (String part : frag.split("&")) {
                    int eq = part.indexOf('=');
                    if (eq <= 0) continue;
                    String k = part.substring(0, eq);
                    String v = Uri.decode(part.substring(eq + 1));
                    if ("t".equals(k)) token = v;
                    else if ("h".equals(k) && (h == null || h.isEmpty())) h = v;
                    else if ("p".equals(k) && (p == null || p.isEmpty())) p = v;
                }
            }
            if ((h == null || h.isEmpty()) && uri.getHost() != null && !"pair".equals(uri.getHost())) {
                h = uri.getHost();
                if (uri.getPort() > 0) p = String.valueOf(uri.getPort());
            }
            if (h != null && !h.isEmpty() && token != null && !token.isEmpty()) {
                claimOneTimeTokenAsync(h + ":" + (p != null && !p.isEmpty() ? p : "47321"), token);
                return false;
            }
        }
        return changed;
    }

    private void claimOneTimeTokenAsync(String hostAndPort, String token) {
        runOnUiThread(() -> showFirstLaunchPairScreen("Waiting for you to tap Allow on your Mac…"));
        new Thread(() -> {
            HttpURLConnection conn = null;
            try {
                byte[] privKey = PairingClaimV3.generatePrivateKey();
                byte[] pubKey = PairingClaimV3.publicKeyFromPrivate(privKey);
                String pubB64 = Base64.getEncoder().encodeToString(pubKey);
                String deviceName = (Build.MODEL != null && !Build.MODEL.isEmpty()) ? Build.MODEL : "Android phone";
                JSONObject req = new JSONObject();
                req.put("token", token);
                req.put("deviceName", deviceName);
                req.put("platform", "android");
                req.put("ephemeralPubKeyBase64", pubB64);

                String urlStr = hostAndPort.startsWith("http")
                        ? hostAndPort + "/v1/pair/claim"
                        : "http://" + hostAndPort + "/v1/pair/claim";
                conn = (HttpURLConnection) new URL(urlStr).openConnection();
                conn.setRequestMethod("POST");
                conn.setConnectTimeout(10_000);
                conn.setReadTimeout(65_000);
                conn.setDoOutput(true);
                conn.setRequestProperty("Content-Type", "application/json");
                byte[] bodyBytes = req.toString().getBytes(StandardCharsets.UTF_8);
                try (OutputStream os = conn.getOutputStream()) {
                    os.write(bodyBytes);
                }
                int code = conn.getResponseCode();
                InputStream is = (code >= 200 && code < 300) ? conn.getInputStream() : conn.getErrorStream();
                String respText = "";
                if (is != null) {
                    ByteArrayOutputStream baos = new ByteArrayOutputStream();
                    byte[] buf = new byte[4096];
                    int n;
                    while ((n = is.read(buf)) != -1) baos.write(buf, 0, n);
                    respText = new String(baos.toByteArray(), StandardCharsets.UTF_8);
                }
                if (code != 200) {
                    String err = "Could not pair with your Mac.";
                    if (code == 410) err = "That code expired. Tap New code on your Mac.";
                    else if (code == 409) err = "That code was already used. Tap New code on your Mac.";
                    else if (code == 403) err = "Pairing was denied on your Mac.";
                    else if (code == 408) err = "No response on your Mac after 60 seconds. Tap New code and try again.";
                    else if (code == 429) err = "Too many attempts. Wait a minute and try again.";
                    final String finalErr = err;
                    runOnUiThread(() -> showFirstLaunchPairScreen(finalErr));
                    return;
                }
                JSONObject resp = new JSONObject(respText);
                String macPub = resp.getString("macEphemeralPubKeyBase64");
                String encPayload = resp.getString("encryptedPayloadBase64");
                String plainJson = PairingClaimV3.decryptClaimResponseJson(privKey, macPub, encPayload, token);
                JSONObject payload = new JSONObject(plainJson);
                String deviceId = payload.optString("deviceID", "");
                String deviceKey = payload.getString("deviceKeyBase64");
                String macName = payload.optString("macName", hostAndPort);
                SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
                prefs.edit()
                        .putString(KEY_HOST, hostAndPort)
                        .putString("device_id", deviceId)
                        .putString("cache_mac_name", macName)
                        .apply();
                KeystoreSecretStore.putSecret(MainActivity.this, KEY_PAIRING, deviceKey);
                KeystoreSecretStore.putSecret(MainActivity.this, "device_key", deviceKey);
                saveMacToRegistry(hostAndPort, deviceKey);
                runOnUiThread(() -> routeCurrentState(prefs));
            } catch (Exception e) {
                runOnUiThread(() -> showFirstLaunchPairScreen(
                        "Could not reach your Mac. Check that both devices are on the same Wi-Fi."));
            } finally {
                if (conn != null) conn.disconnect();
            }
        }).start();
    }

    private void maybeStartWatcher(SharedPreferences prefs) {
        if (!KeystoreSecretStore.getSecret(this, KEY_PAIRING).isEmpty() && !prefs.getString(KEY_HOST, "").isEmpty()) {
            try {
                startForegroundService(new Intent(this, PilotWatcherService.class));
            } catch (Exception ignored) {}
        }
    }

    private void loadHost(String hostAndPort, String key) {
        String url = hostAndPort.startsWith("http")
                ? hostAndPort
                : "http://" + hostAndPort + "/mobile";
        webView.loadUrl(url);
    }

    private void showFirstLaunchPairScreen() {
        showFirstLaunchPairScreen("");
    }

    private void showFirstLaunchPairScreen(String initialError) {
        String safeErr = initialError == null ? "" : initialError.replace("<", "&lt;").replace(">", "&gt;");
        String html = "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'/>"
                + "<meta name='viewport' content='width=device-width,initial-scale=1'/>"
                + "<style>"
                + "body{margin:0;background:#000;color:#E8E8E8;font-family:sans-serif;padding:40px 24px;display:flex;flex-direction:column;gap:16px;min-height:100vh;box-sizing:border-box;}"
                + ".lbl{font-family:monospace;font-size:12px;font-weight:700;letter-spacing:.08em;color:#FFF;}"
                + "p{margin:0;font-size:15px;line-height:1.5;color:#999;}"
                + "input{width:100%;box-sizing:border-box;background:#111;color:#E8E8E8;border:1px solid #333;border-radius:8px;padding:14px 12px;font-family:monospace;font-size:13px;}"
                + ".row{display:flex;gap:10px;}"
                + "button{flex:1;min-height:48px;border-radius:999px;font-family:monospace;font-size:11px;font-weight:700;letter-spacing:.08em;cursor:pointer;}"
                + ".pri{background:#FFF;color:#000;border:1px solid #FFF;}"
                + ".sec{background:transparent;color:#E8E8E8;border:1px solid #333;}"
                + "#err{color:#D71921;font-family:monospace;font-size:11px;min-height:16px;}"
                + "</style></head><body>"
                + "<div class='lbl'>PAIR WITH YOUR MAC</div>"
                + "<p>Scan the one-time QR code on your Mac, or paste the pairing link here.</p>"
                + "<input id='inp' placeholder='http://192.168.x.x:47321/mobile#t=...&v=3' autocomplete='off' autocapitalize='off' spellcheck='false'/>"
                + "<div id='err'>" + safeErr + "</div>"
                + "<div class='row'>"
                + "<button class='sec' type='button' onclick='pasteFromClip()'>PASTE LINK</button>"
                + "<button class='pri' type='button' onclick='submitLink()'>PAIR</button>"
                + "</div>"
                + "<script>"
                + "function pasteFromClip(){"
                + "  var c = window.AndroidPilot ? AndroidPilot.readClipboard() : '';"
                + "  if(c){ document.getElementById('inp').value = c; submitLink(); }"
                + "  else { document.getElementById('err').textContent = 'Clipboard is empty.'; }"
                + "}"
                + "function submitLink(){"
                + "  var raw = document.getElementById('inp').value.trim();"
                + "  if(!raw){ document.getElementById('err').textContent = 'Paste the link from your Mac first.'; return; }"
                + "  var err = window.AndroidPilot ? AndroidPilot.pairWithLinkError(raw) : 'Pairing unavailable.';"
                + "  if(err){ document.getElementById('err').textContent = err; }"
                + "}"
                + "</script></body></html>";
        webView.loadDataWithBaseURL("https://local.nothingpilot/", html, "text/html", "utf-8", null);
    }

    @Override
    public void onInit(int status) {
        if (status == TextToSpeech.SUCCESS) {
            tts.setLanguage(Locale.US);
            ttsReady = true;
        }
    }

    @Override
    protected void onDestroy() {
        if (hostUpdatedReceiver != null) {
            try { unregisterReceiver(hostUpdatedReceiver); } catch (Exception ignored) {}
        }
        if (tts != null) {
            tts.stop();
            tts.shutdown();
        }
        super.onDestroy();
    }

    public class PilotBridge {
        @JavascriptInterface
        public void speak(String text) {
            if (ttsReady && text != null && !text.isEmpty()) {
                tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "pilot-afk");
            }
        }

        @JavascriptInterface
        public String getAppVersion() {
            return resolveVersionName(MainActivity.this);
        }

        @JavascriptInterface
        public int getVersionCode() {
            return resolveVersionCode(MainActivity.this);
        }

        @JavascriptInterface
        public String readClipboard() {
            try {
                ClipboardManager cm = (ClipboardManager) getSystemService(CLIPBOARD_SERVICE);
                if (cm != null && cm.hasPrimaryClip()) {
                    ClipData clip = cm.getPrimaryClip();
                    if (clip != null && clip.getItemCount() > 0 && clip.getItemAt(0).getText() != null) {
                        return clip.getItemAt(0).getText().toString().trim();
                    }
                }
            } catch (Exception ignored) {}
            return "";
        }

        @JavascriptInterface
        public String getStoredPairingKey() {
            return KeystoreSecretStore.getSecret(MainActivity.this, KEY_PAIRING);
        }

        @JavascriptInterface
        public String getStoredDeviceId() {
            return getSharedPreferences(PREFS, MODE_PRIVATE).getString("device_id", "");
        }

        @JavascriptInterface
        public String pairWithLinkError(String rawLink) {
            if (rawLink == null || rawLink.trim().isEmpty()) {
                return "Paste the link from your Mac first.";
            }
            String trimmed = rawLink.trim();
            if (PairingClaimV3.isLegacyKeyLink(trimmed)) {
                return LEGACY_LINK_ERROR;
            }
            try {
                Uri uri = Uri.parse(trimmed);
                String host = uri.getHost();
                int port = uri.getPort() > 0 ? uri.getPort() : 47321;
                String frag = uri.getFragment();
                String token = "";
                if (frag != null) {
                    for (String part : frag.split("&")) {
                        int eq = part.indexOf('=');
                        if (eq <= 0) continue;
                        String k = part.substring(0, eq);
                        String v = Uri.decode(part.substring(eq + 1));
                        if ("t".equals(k)) token = v;
                        else if ("h".equals(k) && (host == null || host.isEmpty())) host = v;
                        else if ("p".equals(k)) {
                            try { port = Integer.parseInt(v); } catch (Exception ignored) {}
                        }
                    }
                }
                if (host == null || host.isEmpty() || token.isEmpty()) {
                    return "Link must look like http://192.168.x.x:47321/mobile#t=...&v=3";
                }
                claimOneTimeTokenAsync(host + ":" + port, token);
                return "";
            } catch (Exception ignored) {
                return "Link must look like http://192.168.x.x:47321/mobile#t=...&v=3";
            }
        }

        @JavascriptInterface
        public boolean pairWithLink(String rawLink) {
            return pairWithLinkError(rawLink).isEmpty();
        }

        @JavascriptInterface
        public void savePairing(String host, String key) {
            SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
            if (host != null && !host.isEmpty()) prefs.edit().putString(KEY_HOST, host).apply();
            if (key != null && !key.isEmpty()) KeystoreSecretStore.putSecret(MainActivity.this, KEY_PAIRING, key);
            if (host != null && !host.isEmpty() && key != null && !key.isEmpty()) {
                saveMacToRegistry(host, key);
            }
            maybeStartWatcher(prefs);
        }

        @JavascriptInterface
        public int getPairedMacCount() {
            return PairedMacPolicy.decode(KeystoreSecretStore.getSecret(MainActivity.this, "paired_macs_blob")).macs.size();
        }

        @JavascriptInterface
        public void switchNextMac() {
            PairedMacPolicy.RegistryState cur = PairedMacPolicy.decode(KeystoreSecretStore.getSecret(MainActivity.this, "paired_macs_blob"));
            if (cur.macs.size() < 2) return;
            PairedMacPolicy.RegistryState next = PairedMacPolicy.switchNext(cur);
            KeystoreSecretStore.putSecret(MainActivity.this, "paired_macs_blob", PairedMacPolicy.encode(next));
            PairedMacPolicy.MacEntry active = next.active();
            if (active == null) return;
            SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
            prefs.edit()
                    .putString(KEY_HOST, active.host)
                    .putString("device_id", active.deviceId)
                    .putString("cache_mac_name", active.name)
                    .apply();
            KeystoreSecretStore.putSecret(MainActivity.this, KEY_PAIRING, active.pairingKey);
            KeystoreSecretStore.putSecret(MainActivity.this, "device_key", active.deviceKey);
            runOnUiThread(() -> routeCurrentState(prefs));
        }

        @JavascriptInterface
        public void openPairAnotherMac() {
            runOnUiThread(() -> showFirstLaunchPairScreen());
        }
    }

    private void saveMacToRegistry(String host, String key) {
        PairedMacPolicy.RegistryState cur = PairedMacPolicy.decode(KeystoreSecretStore.getSecret(this, "paired_macs_blob"));
        PairedMacPolicy.MacEntry entry = new PairedMacPolicy.MacEntry(
                PairedMacPolicy.macIdForKey(key),
                host,
                host,
                key,
                "",
                ""
        );
        KeystoreSecretStore.putSecret(this, "paired_macs_blob", PairedMacPolicy.encode(PairedMacPolicy.upsert(cur, entry)));
    }
}
