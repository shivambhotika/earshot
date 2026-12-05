package com.nothingpilot.mobile;

/**
 * Pure policy for Android Home-Screen Widget, Quick Settings Tile, and X-Pilot-Channel signing.
 * Guarantees:
 *  - Widget APPROVE button is visible ONLY for Safe approvals with summary visible (never counts-only).
 *  - Counts-only mode never leaks command text.
 *  - Tile never approves or denies.
 */
public final class WidgetAndChannelPolicy {
    public static final String CHANNEL_APP = "app";
    public static final String CHANNEL_NOTIFICATION = "notification";
    public static final String CHANNEL_WIDGET = "widget";
    public static final String CHANNEL_TILE = "tile";
    public static final String CHANNEL_GLYPH = "glyph";

    public static boolean canWidgetShowApprove(String riskTier, String approvalId, boolean countsOnly) {
        if (countsOnly) return false;
        if (approvalId == null || approvalId.trim().isEmpty()) return false;
        return "safe".equalsIgnoreCase(riskTier);
    }

    public static String formatWidgetSummary(String summary, boolean countsOnly, int pendingCount) {
        if (pendingCount <= 0) return "All clear";
        if (countsOnly) {
            return pendingCount + " waiting — open Pilot";
        }
        String clean = summary == null ? "" : summary.trim();
        if (clean.isEmpty()) return pendingCount + " waiting";
        if (clean.length() > 72) return clean.substring(0, 69) + "...";
        return clean;
    }

    public static String formatStaleAge(long updatedAtMs, long nowMs) {
        if (updatedAtMs <= 0) return "";
        long diffMs = nowMs - updatedAtMs;
        if (diffMs <= 120_000L) return "";
        long mins = Math.max(2L, diffMs / 60_000L);
        return "UPDATED " + mins + "m AGO";
    }

    public static String tileSubtitle(boolean paired, boolean macOnline, int pendingCount, int snoozeMins) {
        if (!paired) return "Pair with Mac";
        if (!macOnline) return "Mac offline";
        if (snoozeMins > 0) return "Snoozed " + snoozeMins + "m";
        if (pendingCount > 0) return pendingCount + " waiting";
        return "Clear";
    }

    public static String channelHmacMessage(String method, String path, String ts, String channel, String body) {
        String c = channel == null ? "" : channel;
        String b = body == null ? "" : body;
        return method + path + ts + c + b;
    }
}
