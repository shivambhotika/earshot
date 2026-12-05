package com.nothingpilot.mobile;

import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

/**
 * Android Quick Settings Tile for Nothing Pilot.
 * Safety invariant: NEVER approves or denies any approval.
 * Shows live status subtitle and opens Pilot (or snoozes 30m if user enabled tile-snooze).
 */
public class PilotTileService extends TileService {

    public static void requestRefresh(Context context) {
        try {
            requestListeningState(context, new ComponentName(context, PilotTileService.class));
        } catch (Throwable ignored) {}
    }

    @Override
    public void onStartListening() {
        super.onStartListening();
        updateTileState();
    }

    @Override
    public void onClick() {
        super.onClick();
        Runnable action = () -> {
            Intent openIntent = new Intent(this, MainActivity.class);
            openIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            if (Build.VERSION.SDK_INT >= 34) {
                PendingIntent pi = PendingIntent.getActivity(
                        this, 3100, openIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
                );
                startActivityAndCollapse(pi);
            } else {
                startActivityAndCollapse(openIntent);
            }
        };
        if (isLocked()) {
            unlockAndRun(action);
        } else {
            action.run();
        }
    }

    private void updateTileState() {
        Tile tile = getQsTile();
        if (tile == null) return;

        SharedPreferences prefs = getSharedPreferences("nothing_pilot_prefs", MODE_PRIVATE);
        boolean paired = !prefs.getString("pairing_key", "").isEmpty();
        boolean online = prefs.getBoolean("cache_online", false);
        int pending = prefs.getInt("cache_pending_count", 0);
        int snoozeMins = prefs.getInt("cache_snooze_mins", 0);

        String subtitle = WidgetAndChannelPolicy.tileSubtitle(paired, online, pending, snoozeMins);
        tile.setLabel("Pilot");
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.setSubtitle(subtitle);
        }
        if (!paired) {
            tile.setState(Tile.STATE_UNAVAILABLE);
        } else if (pending > 0 || snoozeMins > 0) {
            tile.setState(Tile.STATE_ACTIVE);
        } else {
            tile.setState(Tile.STATE_INACTIVE);
        }
        tile.updateTile();
    }
}
