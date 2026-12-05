#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/AndroidPolicyTests.java" <<'EOF'
import com.nothingpilot.mobile.NotificationPolicy;
import com.nothingpilot.mobile.GlyphPatternPolicy;
import com.nothingpilot.mobile.UpdateVersionPolicy;
import java.util.Arrays;

public class AndroidPolicyTests {
    private static void check(boolean cond, String msg) {
        if (!cond) throw new AssertionError("FAIL: " + msg);
    }

    public static void main(String[] args) {
        // Phase 7: NotificationPolicy — Safe/Standard allow APPROVE+DENY; Elevated/Critical allow DENY+OPEN only!
        check(NotificationPolicy.CHANNEL_SAFE.equals(NotificationPolicy.channelForRisk("safe")), "safe channel");
        check(NotificationPolicy.CHANNEL_STANDARD.equals(NotificationPolicy.channelForRisk("standard")), "standard channel");
        check(NotificationPolicy.CHANNEL_RISKY.equals(NotificationPolicy.channelForRisk("elevated")), "elevated channel");
        check(NotificationPolicy.CHANNEL_RISKY.equals(NotificationPolicy.channelForRisk("critical")), "critical channel");

        check(Arrays.equals(new String[]{"APPROVE", "DENY"}, NotificationPolicy.actionLabelsForRisk("safe")), "safe actions");
        check(Arrays.equals(new String[]{"APPROVE", "DENY"}, NotificationPolicy.actionLabelsForRisk("standard")), "standard actions");
        check(Arrays.equals(new String[]{"DENY", "OPEN"}, NotificationPolicy.actionLabelsForRisk("elevated")), "elevated no approve");
        check(Arrays.equals(new String[]{"DENY", "OPEN"}, NotificationPolicy.actionLabelsForRisk("critical")), "critical no approve");
        check(NotificationPolicy.formatBody("rm -rf /", "critical").contains("Review on your phone or Mac."), "critical body hint");

        // Phase 8: GlyphPatternPolicy — DND, face-down, and risk tier mapping
        check(GlyphPatternPolicy.isFaceDown(-9.6f), "face down true");
        check(!GlyphPatternPolicy.isFaceDown(9.8f), "face up false");
        check(GlyphPatternPolicy.selectPattern("critical", false, true, true, false) == GlyphPatternPolicy.Pattern.NONE, "disabled -> NONE");
        check(GlyphPatternPolicy.selectPattern("critical", true, true, true, true) == GlyphPatternPolicy.Pattern.NONE, "DND -> NONE");
        check(GlyphPatternPolicy.selectPattern("critical", true, true, false, false) == GlyphPatternPolicy.Pattern.NONE, "face up when face-down-only -> NONE");
        check(GlyphPatternPolicy.selectPattern("critical", true, true, true, false) == GlyphPatternPolicy.Pattern.URGENT_BREATHE, "critical -> URGENT_BREATHE");
        check(GlyphPatternPolicy.selectPattern("standard", true, false, false, false) == GlyphPatternPolicy.Pattern.DOUBLE_PULSE, "standard -> DOUBLE_PULSE");
        check(GlyphPatternPolicy.selectPattern("safe", true, false, false, false) == GlyphPatternPolicy.Pattern.SUBTLE_PULSE, "safe -> SUBTLE_PULSE");
        check(GlyphPatternPolicy.selectPattern("done", true, false, false, false) == GlyphPatternPolicy.Pattern.SOFT_DONE, "done -> SOFT_DONE");

        // Phase 0/1: UpdateVersionPolicy — versionCode comparison (1.0.1 vc=2 -> 0.2.0 vc=3 MUST be newer!)
        check(UpdateVersionPolicy.isUpdateAvailable(2, 3), "vc 2 -> vc 3 is newer even if 1.0.1 -> 0.2.0");
        check(!UpdateVersionPolicy.isUpdateAvailable(3, 3), "vc 3 -> vc 3 not newer");
        check(!UpdateVersionPolicy.isUpdateAvailable(3, 2), "vc 3 -> vc 2 not newer");

        System.out.println("✓ AndroidPolicyTests passed (NotificationPolicy + GlyphPatternPolicy + UpdateVersionPolicy)");
    }
}
EOF

javac -d "$TMP_DIR" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/NotificationPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/GlyphPatternPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/UpdateVersionPolicy.java" \
  "$TMP_DIR/AndroidPolicyTests.java"

java -cp "$TMP_DIR" AndroidPolicyTests
