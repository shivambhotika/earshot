package com.nothingpilot.mobile;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.view.View;
import android.widget.RemoteViews;

/**
 * Nothing Pilot Home-Screen Widget (2x2 & 4x2 RemoteViews).
 * Safety invariant:
 *  - APPROVE button is visible ONLY when the current approval is Safe AND summary is visible.
 *  - Counts-only privacy mode hides command text and hides APPROVE.
 *  - Signs requests with X-Pilot-Channel: widget so the Mac bridge enforces Safe-only on the server.
 */
public class PilotWidgetProvider extends AppWidgetProvider {

    public static void refreshAll(Context context) {
        AppWidgetManager mgr = AppWidgetManager.getInstance(context);
        if (mgr == null) return;
        int[] ids = mgr.getAppWidgetIds(new ComponentName(context, PilotWidgetProvider.class));
        if (ids == null || ids.length == 0) return;
        for (int id : ids) {
            updateOne(context, mgr, id);
        }
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager appWidgetManager, int[] appWidgetIds) {
        for (int appWidgetId : appWidgetIds) {
            updateOne(context, appWidgetManager, appWidgetId);
        }
    }

    private static void updateOne(Context context, AppWidgetManager mgr, int appWidgetId) {
        SharedPreferences prefs = context.getSharedPreferences("nothing_pilot_prefs", Context.MODE_PRIVATE);
        boolean paired = !prefs.getString("pairing_key", "").isEmpty();
        boolean online = prefs.getBoolean("cache_online", false);
        String presence = prefs.getString("cache_presence", "AT DESK");
        String buds = prefs.getString("cache_buds_battery", "--");
        int agents = prefs.getInt("cache_active_agents", 0);
        int pending = prefs.getInt("cache_pending_count", 0);
        int snoozeMins = prefs.getInt("cache_snooze_mins", 0);
        String currentId = prefs.getString("cache_current_id", "");
        String currentRisk = prefs.getString("cache_current_risk", "");
        String currentSummary = prefs.getString("cache_current_summary", "");
        long updatedAt = prefs.getLong("cache_updated_at", 0L);
        boolean countsOnly = prefs.getBoolean("widget_counts_only", false);

        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.widget_pilot);

        Intent openIntent = new Intent(context, MainActivity.class);
        openIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent openPi = PendingIntent.getActivity(
                context, 4100 + appWidgetId, openIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
        );
        views.setOnClickPendingIntent(R.id.widget_btn_open, openPi);
        views.setOnClickPendingIntent(R.id.widget_root, openPi);

        if (!paired) {
            views.setTextViewText(R.id.widget_header, "NOTHING PILOT");
            views.setTextViewText(R.id.widget_buds, "--");
            views.setTextViewText(R.id.widget_pending_count, "--");
            views.setTextColor(R.id.widget_pending_count, Color.parseColor("#888888"));
            views.setTextViewText(R.id.widget_meta, "UNPAIRED");
            views.setTextViewText(R.id.widget_summary, "PAIR WITH YOUR MAC");
            views.setViewVisibility(R.id.widget_stale, View.GONE);
            views.setViewVisibility(R.id.widget_btn_snooze, View.GONE);
            views.setViewVisibility(R.id.widget_btn_approve, View.GONE);
            mgr.updateAppWidget(appWidgetId, views);
            return;
        }

        String header = online ? ("PILOT · " + presence) : "PILOT · OFFLINE";
        views.setTextViewText(R.id.widget_header, header);
        views.setTextViewText(R.id.widget_buds, "BUDS " + buds);
        views.setTextViewText(R.id.widget_pending_count, String.format("%02d", Math.max(0, pending)));
        views.setTextColor(R.id.widget_pending_count, pending > 0 ? Color.parseColor("#D71921") : Color.WHITE);

        String meta = snoozeMins > 0 ? ("SNOOZED " + snoozeMins + "M") : (agents + " AGENTS");
        views.setTextViewText(R.id.widget_meta, meta);
        views.setTextViewText(R.id.widget_summary, WidgetAndChannelPolicy.formatWidgetSummary(currentSummary, countsOnly, pending));

        String stale = WidgetAndChannelPolicy.formatStaleAge(updatedAt, System.currentTimeMillis());
        if (stale.isEmpty()) {
            views.setViewVisibility(R.id.widget_stale, View.GONE);
        } else {
            views.setTextViewText(R.id.widget_stale, stale);
            views.setViewVisibility(R.id.widget_stale, View.VISIBLE);
        }

        views.setViewVisibility(R.id.widget_btn_snooze, View.VISIBLE);
        Intent snoozeIntent = new Intent(context, ApprovalActionReceiver.class);
        snoozeIntent.putExtra("action_type", "snooze");
        snoozeIntent.putExtra("snooze_minutes", 30);
        snoozeIntent.putExtra("channel", WidgetAndChannelPolicy.CHANNEL_WIDGET);
        PendingIntent snoozePi = PendingIntent.getBroadcast(
                context, 4200 + appWidgetId, snoozeIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
        );
        views.setOnClickPendingIntent(R.id.widget_btn_snooze, snoozePi);

        if (pending > 0 && WidgetAndChannelPolicy.canWidgetShowApprove(currentRisk, currentId, countsOnly)) {
            views.setViewVisibility(R.id.widget_btn_approve, View.VISIBLE);
            Intent approveIntent = new Intent(context, ApprovalActionReceiver.class);
            approveIntent.putExtra("action_type", "decide");
            approveIntent.putExtra("approval_id", currentId);
            approveIntent.putExtra("resolution", "allow");
            approveIntent.putExtra("channel", WidgetAndChannelPolicy.CHANNEL_WIDGET);
            PendingIntent approvePi = PendingIntent.getBroadcast(
                    context, 4300 + appWidgetId, approveIntent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
            );
            views.setOnClickPendingIntent(R.id.widget_btn_approve, approvePi);
        } else {
            views.setViewVisibility(R.id.widget_btn_approve, View.GONE);
        }

        mgr.updateAppWidget(appWidgetId, views);
    }
}
