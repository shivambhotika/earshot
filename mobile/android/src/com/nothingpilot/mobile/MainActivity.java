package com.nothingpilot.mobile;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.speech.tts.TextToSpeech;
import android.view.Gravity;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import java.util.Locale;

/**
 * Nothing Pilot — Native Android AFK Companion
 * OLED Black (#000000), connects directly to Mac AgentBridge (:47321/mobile),
 * supports Chrome intent:// extras + nothingpilot://pair deep links,
 * and exposes native Android TextToSpeech + app version to the WebView.
 */
public class MainActivity extends Activity implements TextToSpeech.OnInitListener {
    private static final String PREFS = "nothing_pilot_prefs";
    private static final String KEY_HOST = "mac_host";
    private static final String KEY_PAIRING = "pairing_key";
    private static final String DEFAULT_HOST = "192.168.0.8:47321";
    private static final String APP_VERSION_NAME = "1.0.1";
    private static final int APP_VERSION_CODE = 2;

    private WebView webView;
    private EditText hostInput;
    private TextToSpeech tts;
    private boolean ttsReady = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        getWindow().setStatusBarColor(Color.BLACK);
        getWindow().setNavigationBarColor(Color.BLACK);

        tts = new TextToSpeech(this, this);

        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        applyPairingFromIntent(getIntent(), prefs);
        String savedHost = prefs.getString(KEY_HOST, DEFAULT_HOST);

        maybeStartWatcher(prefs);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.BLACK);

        // Minimal Nothing-styled Mac Host Bar
        LinearLayout bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setBackgroundColor(Color.parseColor("#0A0A0A"));
        bar.setPadding(24, 18, 24, 18);
        bar.setGravity(Gravity.CENTER_VERTICAL);

        hostInput = new EditText(this);
        hostInput.setText(savedHost);
        hostInput.setTextColor(Color.parseColor("#E8E8E8"));
        hostInput.setHint("Mac IP:47321");
        hostInput.setHintTextColor(Color.parseColor("#666666"));
        hostInput.setTypeface(Typeface.MONOSPACE);
        hostInput.setTextSize(12);
        hostInput.setSingleLine(true);
        hostInput.setBackgroundColor(Color.parseColor("#111111"));
        hostInput.setPadding(20, 14, 20, 14);
        LinearLayout.LayoutParams inputParams = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        bar.addView(hostInput, inputParams);

        Button connectBtn = new Button(this);
        connectBtn.setText("LINK");
        connectBtn.setTextColor(Color.BLACK);
        connectBtn.setBackgroundColor(Color.WHITE);
        connectBtn.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        connectBtn.setTextSize(11);
        LinearLayout.LayoutParams btnParams = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        btnParams.setMargins(16, 0, 0, 0);
        connectBtn.setOnClickListener(v -> {
            String target = hostInput.getText().toString().trim();
            if (!target.isEmpty()) {
                prefs.edit().putString(KEY_HOST, target).apply();
                loadHost(target);
            }
        });
        bar.addView(connectBtn, btnParams);
        root.addView(bar, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        webView = new WebView(this);
        webView.setBackgroundColor(Color.BLACK);
        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        webView.setWebViewClient(new WebViewClient());
        webView.addJavascriptInterface(new PilotBridge(), "AndroidPilot");

        root.addView(webView, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);

        loadHost(savedHost);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        if (applyPairingFromIntent(intent, prefs)) {
            String updatedHost = prefs.getString(KEY_HOST, DEFAULT_HOST);
            if (hostInput != null) hostInput.setText(updatedHost);
            maybeStartWatcher(prefs);
            loadHost(updatedHost);
        }
    }

    private boolean applyPairingFromIntent(Intent intent, SharedPreferences prefs) {
        if (intent == null) return false;
        boolean changed = false;

        // 1. Preferred: Chrome intent:// string extras (key never in URL query string)
        String extraHost = intent.getStringExtra("pilot_host");
        String extraPort = intent.getStringExtra("pilot_port");
        String extraKey = intent.getStringExtra("pilot_key");
        if (extraHost != null && !extraHost.isEmpty()) {
            String combined = extraHost.contains(":")
                    ? extraHost
                    : extraHost + ":" + ((extraPort != null && !extraPort.isEmpty()) ? extraPort : "47321");
            prefs.edit().putString(KEY_HOST, combined).apply();
            changed = true;
        }
        if (extraKey != null && !extraKey.isEmpty()) {
            prefs.edit().putString(KEY_PAIRING, extraKey).apply();
            changed = true;
        }

        // 2. Legacy: nothingpilot://pair?host=...&port=...#key=...
        Uri uri = intent.getData();
        if (uri != null) {
            String h = uri.getQueryParameter("host");
            String p = uri.getQueryParameter("port");
            String k = uri.getQueryParameter("key");
            if ((k == null || k.isEmpty()) && uri.getFragment() != null && uri.getFragment().startsWith("key=")) {
                k = Uri.decode(uri.getFragment().substring(4));
            }
            if (h != null && !h.isEmpty()) {
                prefs.edit().putString(KEY_HOST, h + ":" + (p != null ? p : "47321")).apply();
                changed = true;
            }
            if (k != null && !k.isEmpty()) {
                prefs.edit().putString(KEY_PAIRING, k).apply();
                changed = true;
            }
        }
        return changed;
    }

    private void maybeStartWatcher(SharedPreferences prefs) {
        if (!prefs.getString(KEY_PAIRING, "").isEmpty()) {
            try {
                startForegroundService(new Intent(this, PilotWatcherService.class));
            } catch (Exception ignored) {}
        }
    }

    private void loadHost(String hostAndPort) {
        String url = hostAndPort.startsWith("http")
                ? hostAndPort
                : "http://" + hostAndPort + "/mobile";
        // Hand the pairing key to the web companion via URL fragment (#key=...)
        String key = getSharedPreferences(PREFS, MODE_PRIVATE).getString(KEY_PAIRING, "");
        if (!url.contains("#") && key != null && !key.isEmpty()) {
            url = url + "#key=" + Uri.encode(key);
        }
        webView.loadUrl(url);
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
            return APP_VERSION_NAME;
        }

        @JavascriptInterface
        public int getVersionCode() {
            return APP_VERSION_CODE;
        }

        @JavascriptInterface
        public void savePairing(String host, String key) {
            SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
            SharedPreferences.Editor ed = prefs.edit();
            if (host != null && !host.isEmpty()) ed.putString(KEY_HOST, host);
            if (key != null && !key.isEmpty()) ed.putString(KEY_PAIRING, key);
            ed.apply();
            maybeStartWatcher(prefs);
        }
    }
}
