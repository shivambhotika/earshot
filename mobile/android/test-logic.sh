#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/AndroidPolicyTests.java" <<'EOF'
import com.nothingpilot.mobile.NotificationPolicy;
import com.nothingpilot.mobile.GlyphPatternPolicy;
import com.nothingpilot.mobile.UpdateVersionPolicy;
import com.nothingpilot.mobile.WidgetAndChannelPolicy;
import com.nothingpilot.mobile.PilotCrypto;
import java.util.Arrays;

public class AndroidPolicyTests {
    private static void check(boolean cond, String msg) {
        if (!cond) throw new AssertionError("FAIL: " + msg);
    }

    public static void main(String[] args) {
        // NotificationPolicy (v0.2.0): Safe ONLY allows APPROVE+DENY; Standard/Elevated/Critical allow DENY+OPEN only!
        check(NotificationPolicy.CHANNEL_SAFE.equals(NotificationPolicy.channelForRisk("safe")), "safe channel");
        check(NotificationPolicy.CHANNEL_STANDARD.equals(NotificationPolicy.channelForRisk("standard")), "standard channel");
        check(NotificationPolicy.CHANNEL_RISKY.equals(NotificationPolicy.channelForRisk("elevated")), "elevated channel");
        check(NotificationPolicy.CHANNEL_RISKY.equals(NotificationPolicy.channelForRisk("critical")), "critical channel");

        check(Arrays.equals(new String[]{"APPROVE", "DENY"}, NotificationPolicy.actionLabelsForRisk("safe")), "safe actions");
        check(Arrays.equals(new String[]{"DENY", "OPEN"}, NotificationPolicy.actionLabelsForRisk("standard")), "standard no approve");
        check(Arrays.equals(new String[]{"DENY", "OPEN"}, NotificationPolicy.actionLabelsForRisk("elevated")), "elevated no approve");
        check(Arrays.equals(new String[]{"DENY", "OPEN"}, NotificationPolicy.actionLabelsForRisk("critical")), "critical no approve");
        check(NotificationPolicy.formatBody("rm -rf /", "critical").contains("Review on your phone or Mac."), "critical body hint");

        // GlyphPatternPolicy — DND, face-down, and risk tier mapping
        check(GlyphPatternPolicy.isFaceDown(-9.6f), "face down true");
        check(!GlyphPatternPolicy.isFaceDown(9.8f), "face up false");
        check(GlyphPatternPolicy.selectPattern("critical", false, true, true, false) == GlyphPatternPolicy.Pattern.NONE, "disabled -> NONE");
        check(GlyphPatternPolicy.selectPattern("critical", true, true, true, true) == GlyphPatternPolicy.Pattern.NONE, "DND -> NONE");
        check(GlyphPatternPolicy.selectPattern("critical", true, true, false, false) == GlyphPatternPolicy.Pattern.NONE, "face up when face-down-only -> NONE");
        check(GlyphPatternPolicy.selectPattern("critical", true, true, true, false) == GlyphPatternPolicy.Pattern.URGENT_BREATHE, "critical -> URGENT_BREATHE");
        check(GlyphPatternPolicy.selectPattern("standard", true, false, false, false) == GlyphPatternPolicy.Pattern.DOUBLE_PULSE, "standard -> DOUBLE_PULSE");
        check(GlyphPatternPolicy.selectPattern("safe", true, false, false, false) == GlyphPatternPolicy.Pattern.SUBTLE_PULSE, "safe -> SUBTLE_PULSE");
        check(GlyphPatternPolicy.selectPattern("done", true, false, false, false) == GlyphPatternPolicy.Pattern.SOFT_DONE, "done -> SOFT_DONE");

        // UpdateVersionPolicy — versionCode comparison (1.0.1 vc=2 -> 0.2.0 vc=3 MUST be newer!)
        check(UpdateVersionPolicy.isUpdateAvailable(2, 3), "vc 2 -> vc 3 is newer even if 1.0.1 -> 0.2.0");
        check(!UpdateVersionPolicy.isUpdateAvailable(3, 3), "vc 3 -> vc 3 not newer");
        check(!UpdateVersionPolicy.isUpdateAvailable(3, 2), "vc 3 -> vc 2 not newer");

        // WidgetAndChannelPolicy — Safe-only approve, counts-only privacy, stale age, tile subtitle, channel HMAC
        check(WidgetAndChannelPolicy.canWidgetShowApprove("safe", "id-1", false), "widget approves safe when summary visible");
        check(!WidgetAndChannelPolicy.canWidgetShowApprove("safe", "id-1", true), "widget hides approve in counts-only mode");
        check(!WidgetAndChannelPolicy.canWidgetShowApprove("standard", "id-1", false), "widget never approves standard");
        check(!WidgetAndChannelPolicy.canWidgetShowApprove("elevated", "id-1", false), "widget never approves elevated");
        check(!WidgetAndChannelPolicy.canWidgetShowApprove("critical", "id-1", false), "widget never approves critical");
        check(!WidgetAndChannelPolicy.canWidgetShowApprove("safe", "", false), "widget needs approval id");
        check("2 waiting — open Pilot".equals(WidgetAndChannelPolicy.formatWidgetSummary("git push --force", true, 2)), "counts-only hides command");
        check("UPDATED 3m AGO".equals(WidgetAndChannelPolicy.formatStaleAge(0L + 1000L, 1000L + 185_000L)), "stale age > 2m");
        check("".equals(WidgetAndChannelPolicy.formatStaleAge(1000L, 1000L + 60_000L)), "fresh < 2m");
        check("Pair with Mac".equals(WidgetAndChannelPolicy.tileSubtitle(false, true, 0, 0)), "tile unpaired");
        check("Mac offline".equals(WidgetAndChannelPolicy.tileSubtitle(true, false, 0, 0)), "tile offline");
        check("Snoozed 30m".equals(WidgetAndChannelPolicy.tileSubtitle(true, true, 2, 30)), "tile snoozed");
        check("2 waiting".equals(WidgetAndChannelPolicy.tileSubtitle(true, true, 2, 0)), "tile pending");
        check("Clear".equals(WidgetAndChannelPolicy.tileSubtitle(true, true, 0, 0)), "tile clear");
        check("POST/v1/snooze123widget{\"minutes\":30}".equals(
            WidgetAndChannelPolicy.channelHmacMessage("POST", "/v1/snooze", "123", "widget", "{\"minutes\":30}")), "channel HMAC format");

        // PilotCrypto (v0.2.2): AES-256-GCM E2EE round-trip + wrong-key rejection
        try {
            String keyA = "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=";
            String keyB = "ZmVkY2JhOTg3NjU0MzIxMGZlZGNiYTk4NzY1NDMyMTA=";
            String plain = "{\"summary\":\"swift test\",\"risk\":\"safe\"}";
            String enc = PilotCrypto.encryptBase64(plain, keyA);
            check(!enc.contains("swift test"), "ciphertext hides plaintext");
            check(plain.equals(PilotCrypto.decryptBase64(enc, keyA)), "AES-GCM decrypt roundtrip");
            boolean failedWithWrongKey = false;
            try { PilotCrypto.decryptBase64(enc, keyB); } catch (Exception expected) { failedWithWrongKey = true; }
            check(failedWithWrongKey, "AES-GCM rejects wrong key");
        } catch (Exception e) {
            throw new AssertionError("PilotCrypto failed: " + e.getMessage());
        }

        System.out.println("✓ AndroidPolicyTests passed (NotificationPolicy + GlyphPatternPolicy + UpdateVersionPolicy + WidgetAndChannelPolicy + PilotCrypto)");
    }
}
EOF

javac -d "$TMP_DIR" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/NotificationPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/GlyphPatternPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/UpdateVersionPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/WidgetAndChannelPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/PilotCrypto.java" \
  "$TMP_DIR/AndroidPolicyTests.java"

java -cp "$TMP_DIR" AndroidPolicyTests
