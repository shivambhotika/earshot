package com.nothingpilot.mobile;

/**
 * Pure policy deciding whether and how Nothing Phone Glyph lights should trigger.
 * Always respects user toggle, face-down preference, and Android Do Not Disturb.
 */
public final class GlyphPatternPolicy {
    public enum Pattern {
        NONE(0, 0),
        SUBTLE_PULSE(1, 220),
        DOUBLE_PULSE(2, 260),
        URGENT_BREATHE(3, 420),
        SOFT_DONE(1, 180);

        public final int pulses;
        public final int durationMs;

        Pattern(int pulses, int durationMs) {
            this.pulses = pulses;
            this.durationMs = durationMs;
        }
    }

    /** Returns true when accelerometer Z reading indicates the phone is resting face-down. */
    public static boolean isFaceDown(float accelZ) {
        return accelZ < -7.5f;
    }

    /**
     * Selects the Glyph light pattern for an incoming event.
     *
     * @param riskTier          "safe", "standard", "elevated", "critical", or "done"
     * @param glyphEnabled      user toggle GLYPH LIGHTS
     * @param onlyWhenFaceDown  user toggle GLYPH ONLY WHEN FACE DOWN
     * @param phoneIsFaceDown   true if accelerometer reports face-down
     * @param isDndActive       true if Android Do Not Disturb is active
     */
    public static Pattern selectPattern(
            String riskTier,
            boolean glyphEnabled,
            boolean onlyWhenFaceDown,
            boolean phoneIsFaceDown,
            boolean isDndActive
    ) {
        if (!glyphEnabled || isDndActive) return Pattern.NONE;
        if (onlyWhenFaceDown && !phoneIsFaceDown) return Pattern.NONE;
        String r = riskTier == null ? "" : riskTier.toLowerCase();
        if ("critical".equals(r) || "elevated".equals(r)) return Pattern.URGENT_BREATHE;
        if ("standard".equals(r)) return Pattern.DOUBLE_PULSE;
        if ("safe".equals(r)) return Pattern.SUBTLE_PULSE;
        if ("done".equals(r)) return Pattern.SOFT_DONE;
        return Pattern.NONE;
    }
}
