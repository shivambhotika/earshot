package com.nothingpilot.mobile;

/**
 * Pure notification policy for Android + Wear OS bridging.
 * Guarantees Elevated/Critical approvals NEVER expose an Approve notification/watch action.
 */
public final class NotificationPolicy {
    public static final String CHANNEL_SAFE = "pilot_safe";
    public static final String CHANNEL_STANDARD = "pilot_standard";
    public static final String CHANNEL_RISKY = "pilot_risky";
    public static final String CHANNEL_DONE = "pilot_done";

    public static final long[] VIBRATE_SAFE = new long[]{0, 40};
    public static final long[] VIBRATE_STANDARD = new long[]{0, 60, 50, 60};
    public static final long[] VIBRATE_RISKY = new long[]{0, 120, 70, 120, 70, 180};
    public static final long[] VIBRATE_DONE = new long[]{0, 30};

    public static String channelForRisk(String riskTier) {
        String r = riskTier == null ? "standard" : riskTier.toLowerCase();
        if ("safe".equals(r)) return CHANNEL_SAFE;
        if ("elevated".equals(r) || "critical".equals(r)) return CHANNEL_RISKY;
        return CHANNEL_STANDARD;
    }

    public static boolean allowsDirectApproveAction(String riskTier) {
        String r = riskTier == null ? "standard" : riskTier.toLowerCase();
        // v0.2.0 safety invariant: notification & watch actions can approve SAFE items ONLY.
        return "safe".equals(r);
    }

    public static String[] actionLabelsForRisk(String riskTier) {
        if (allowsDirectApproveAction(riskTier)) {
            return new String[]{"APPROVE", "DENY"};
        }
        return new String[]{"DENY", "OPEN"};
    }

    public static String formatBody(String summary, String riskTier) {
        String clean = summary == null ? "Needs approval" : summary.trim();
        if (clean.length() > 60) {
            clean = clean.substring(0, 57) + "...";
        }
        if (!allowsDirectApproveAction(riskTier)) {
            return clean + " — Review on your phone or Mac.";
        }
        return clean;
    }
}
