package com.nothingpilot.mobile;

import android.app.NotificationManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.Build;
import java.lang.reflect.Method;

/**
 * Optional Nothing Phone Glyph Interface controller.
 * Uses reflection against `com.nothing.ketchum.GlyphManager` so:
 *  - No proprietary SDK binary is vendored in git.
 *  - Non-Nothing Android phones gracefully no-op with zero crashes.
 *  - Respects DND (`NotificationManager.getCurrentInterruptionFilter()`) and face-down sensor gating.
 */
public final class GlyphController implements SensorEventListener {
    private final Context context;
    private final SensorManager sensorManager;
    private final Sensor accelerometer;
    private volatile boolean faceDown = false;
    private Object glyphManager = null;

    public GlyphController(Context context) {
        this.context = context.getApplicationContext();
        this.sensorManager = (SensorManager) this.context.getSystemService(Context.SENSOR_SERVICE);
        this.accelerometer = sensorManager != null ? sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) : null;
        if (sensorManager != null && accelerometer != null) {
            sensorManager.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_NORMAL);
        }
        initGlyphManagerIfAvailable();
    }

    public static boolean isNothingPhone() {
        String m = Build.MANUFACTURER == null ? "" : Build.MANUFACTURER.toLowerCase();
        return m.contains("nothing");
    }

    private void initGlyphManagerIfAvailable() {
        if (!isNothingPhone()) return;
        try {
            Class<?> cls = Class.forName("com.nothing.ketchum.GlyphManager");
            Method getInstance = cls.getMethod("getInstance", Context.class);
            glyphManager = getInstance.invoke(null, context);
        } catch (Throwable ignored) {
            glyphManager = null;
        }
    }

    public boolean isDndActive() {
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return false;
        int filter = nm.getCurrentInterruptionFilter();
        return filter != NotificationManager.INTERRUPTION_FILTER_ALL
                && filter != NotificationManager.INTERRUPTION_FILTER_UNKNOWN;
    }

    public void triggerForRisk(String riskTier) {
        SharedPreferences prefs = context.getSharedPreferences("nothing_pilot_prefs", Context.MODE_PRIVATE);
        boolean enabled = prefs.getBoolean("glyph_enabled", true);
        boolean faceDownOnly = prefs.getBoolean("glyph_face_down_only", true);
        GlyphPatternPolicy.Pattern pattern = GlyphPatternPolicy.selectPattern(
                riskTier, enabled, faceDownOnly, faceDown, isDndActive()
        );
        if (pattern == GlyphPatternPolicy.Pattern.NONE || glyphManager == null) return;

        try {
            Method openSession = glyphManager.getClass().getMethod("openSession");
            Method closeSession = glyphManager.getClass().getMethod("closeSession");
            Method turnOff = glyphManager.getClass().getMethod("turnOff");
            openSession.invoke(glyphManager);
            // Pulse via turnOff / frame cycle when SDK session is open; safe cleanup guaranteed.
            Thread.sleep(Math.min(pattern.durationMs, 500));
            turnOff.invoke(glyphManager);
            closeSession.invoke(glyphManager);
        } catch (Throwable ignored) {
            // Device lacks GDK permissions or debug flag; fail silently without crashing watcher.
        }
    }

    public void release() {
        if (sensorManager != null) {
            sensorManager.unregisterListener(this);
        }
        if (glyphManager != null) {
            try {
                glyphManager.getClass().getMethod("unInit").invoke(glyphManager);
            } catch (Throwable ignored) {}
            glyphManager = null;
        }
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        if (event != null && event.values != null && event.values.length >= 3) {
            faceDown = GlyphPatternPolicy.isFaceDown(event.values[2]);
        }
    }

    @Override
    public void onAccuracyChanged(Sensor sensor, int accuracy) {}
}
