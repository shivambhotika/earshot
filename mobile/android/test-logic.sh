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
import com.nothingpilot.mobile.BridgeCryptoV2;
import com.nothingpilot.mobile.PairedMacPolicy;
import com.nothingpilot.mobile.PairingClaimV3;
import java.util.Base64;
import com.sun.net.httpserver.HttpServer;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.URL;
import java.nio.charset.StandardCharsets;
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

        // S1 & S2 Cross-Language Vectors (docs/test-vectors/bridge-v2.json): Swift <-> Java exact parity!
        try {
            String master = "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=";
            BridgeCryptoV2.KeySchedule sched = new BridgeCryptoV2.KeySchedule(master);
            check("a9e3a8d8dd75f7db6dba390aaca707ab60cd2ef76ea1cd1138545f2419cc83b7".equals(BridgeCryptoV2.toHex(sched.kSig)), "HKDF kSig matches Swift vector");
            check("9c074eb8fc41f7d593f72fab7722c45d94ab269813d9b879e733c4b1592bde59".equals(BridgeCryptoV2.toHex(sched.kEnc)), "HKDF kEnc matches Swift vector");
            check("7a7b87c94aa2ed944a47235cab9dde0cca76c03c735d246f34e482d58db678e6".equals(BridgeCryptoV2.toHex(sched.kMacProof)), "HKDF kMacProof matches Swift vector");
            check("np-61020402".equals(BridgeCryptoV2.bonjourInstanceName(master)), "S4 bonjourID matches Swift vector");

            byte[] reqBody = "{\"resolution\":\"allow\"}".getBytes(StandardCharsets.UTF_8);
            String sig = BridgeCryptoV2.signV2(sched, "POST", "/v1/approvals/abc123/decide?foo=1", "1796500000", "app", "1", "bm9uY2UtMTYtYnl0ZXM=", reqBody);
            check("783143004f05c4158c54d5f45ed6d411db9c4f3a9baad591c34f6f9f81551aa2".equals(sig), "v2 signature matches Swift vector");

            String p200 = BridgeCryptoV2.macProof(sched, "bm9uY2UtMTYtYnl0ZXM=", 200, "{\"ok\":true}".getBytes(StandardCharsets.UTF_8));
            String p204 = BridgeCryptoV2.macProof(sched, "bm9uY2UtMTYtYnl0ZXM=", 204, new byte[0]);
            check("00088751e1a0b019fa536420e0f8e016d33092a5138c8a12532cd4216fbbddb3".equals(p200), "S1 proof200 matches Swift vector");
            check("8cb2e6c2d4c99dfe1d44f5e3d2e19bac375ccabb344a59f239b83574d936a0cb".equals(p204), "S1 proof204 matches Swift vector");

            String decFromSwift = BridgeCryptoV2.decryptBase64("AQIDBAUGBwgJCgsMs0FzlJA8yxRdtxd5MtTPFkm5ffWc7CJgPsBYlNecidL6dlidb/c=", sched);
            check("{\"resolution\":\"allow\"}".equals(decFromSwift), "AES-GCM decrypt of Swift ciphertext matches");

            // S1 Rogue Server Test: HTTP 200 without X-Pilot-Proof MUST be rejected!
            HttpServer rogue = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
            rogue.createContext("/v1/state", ex -> {
                byte[] resp = "{\"sessions\":[]}".getBytes(StandardCharsets.UTF_8);
                ex.sendResponseHeaders(200, resp.length);
                try (OutputStream os = ex.getResponseBody()) { os.write(resp); }
            });
            rogue.start();
            try {
                int port = rogue.getAddress().getPort();
                HttpURLConnection c = (HttpURLConnection) new URL("http://127.0.0.1:" + port + "/v1/state").openConnection();
                int rc = c.getResponseCode();
                String proofHdr = c.getHeaderField("X-Pilot-Proof");
                check(rc == 200, "rogue returned 200");
                check(!BridgeCryptoV2.verifyMacProof(sched, "bm9uY2UtMTYtYnl0ZXM=", rc, "{\"sessions\":[]}".getBytes(StandardCharsets.UTF_8), proofHdr),
                        "S1 rogue server without proof MUST be rejected");
            } finally {
                rogue.stop(0);
            }
        } catch (Exception e) {
            throw new AssertionError("BridgeCryptoV2 / S1 test failed: " + e.getMessage());
        }

        // v0.3.0: PairedMacPolicy (Two Macs, One Phone) & shownDigest with diffPreview
        try {
            String dBase = BridgeCryptoV2.shownDigest("standard", "Edit foo.swift", "Edit foo.swift", null);
            String dDiff = BridgeCryptoV2.shownDigest("standard", "Edit foo.swift", "Edit foo.swift", "- let x = 1\n+ let x = 2");
            check(!dBase.equals(dDiff), "shownDigest binds diffPreview when present");

            PairedMacPolicy.RegistryState empty = PairedMacPolicy.decode("");
            PairedMacPolicy.MacEntry macA = new PairedMacPolicy.MacEntry("np-aaaa1111", "Work M3 Max", "192.168.1.10:47321", "keyA", "dev1", "dk1");
            PairedMacPolicy.MacEntry macB = new PairedMacPolicy.MacEntry("np-bbbb2222", "Home Air", "100.88.1.2:47321", "keyB", "dev2", "dk2");
            PairedMacPolicy.RegistryState s1 = PairedMacPolicy.upsert(empty, macA);
            check(s1.macs.size() == 1 && "Claude · repo [SAFE]".equals(
                PairedMacPolicy.formatNotificationTitle("Claude", "repo", "SAFE", "Work M3 Max", s1.macs.size())), "single Mac omits prefix");

            PairedMacPolicy.RegistryState s2 = PairedMacPolicy.upsert(s1, macB);
            check(s2.macs.size() == 2 && "np-bbbb2222".equals(s2.active().id), "second Mac becomes active");
            check("[Home Air] Claude · repo [SAFE]".equals(
                PairedMacPolicy.formatNotificationTitle("Claude", "repo", "SAFE", "Home Air", s2.macs.size())), "multi-Mac adds [MacName] prefix");

            PairedMacPolicy.RegistryState switched = PairedMacPolicy.switchNext(s2);
            check("np-aaaa1111".equals(switched.active().id), "switchNext cycles to other Mac");

            String blob = PairedMacPolicy.encode(switched);
            PairedMacPolicy.RegistryState roundTrip = PairedMacPolicy.decode(blob);
            check(roundTrip.macs.size() == 2 && "np-aaaa1111".equals(roundTrip.active().id), "PairedMacPolicy encode/decode roundtrip");

            // Part B1: Cross-language X25519 + HKDF-SHA256 + AES-256-GCM vector from docs/test-vectors/pair-claim-v3.json
            byte[] vecPhonePriv = Base64.getDecoder().decode("AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=");
            String vecPhonePub = Base64.getEncoder().encodeToString(PairingClaimV3.publicKeyFromPrivate(vecPhonePriv));
            check("B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9/AsrhtHHw=".equals(vecPhonePub), "B1 X25519 public key matches Swift vector");
            String decJson = PairingClaimV3.decryptClaimResponseJson(
                vecPhonePriv,
                "WGmv9FBUlzLLqu1eXfmzCm2jHLDldCutWtShp2jxpns=",
                "AQIDBAUGBwgJCgsMkUoKtC4wg0/NDm4d4CIn2KbY7OUJLrU68+LiMGTSpIDtGDstektsx09n2ujBbpOLKaOw7D92grXz0XBOJWXQBFcDMP6B0TjC1VoqHB+RqxO/podwqlqvQayMyYrRTDpCjYdrekh7VDDmamWk6zQ99V+4lYzmNzFPUthYmHd+bCxI",
                "earshot-v3-vector-token"
            );
            check(decJson.contains("\"deviceID\":\"dev-vec-1\""), "B1 decrypted deviceID matches Swift vector");
            check(decJson.contains("\"macName\":\"Earshot Mac\""), "B1 decrypted macName matches Swift vector");
            check(PairingClaimV3.isLegacyKeyLink("http://192.168.1.5:47321/mobile#key=abc"), "B1 detects legacy #key= link");
            check(!PairingClaimV3.isLegacyKeyLink("http://192.168.1.5:47321/mobile#t=abc&v=3"), "B1 accepts v3 #t= link");
        } catch (Exception e) {
            throw new AssertionError("PairedMacPolicy / diffPreview test failed: " + e.getMessage());
        }

        System.out.println("✓ AndroidPolicyTests passed (NotificationPolicy + GlyphPatternPolicy + UpdateVersionPolicy + WidgetAndChannelPolicy + PilotCrypto + BridgeCryptoV2 + S1 rogue rejection + PairedMacPolicy + diffPreview)");
    }
}
EOF

javac -d "$TMP_DIR" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/NotificationPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/GlyphPatternPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/UpdateVersionPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/WidgetAndChannelPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/PilotCrypto.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/BridgeCryptoV2.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/PairedMacPolicy.java" \
  "$SCRIPT_DIR/src/com/nothingpilot/mobile/PairingClaimV3.java" \
  "$TMP_DIR/AndroidPolicyTests.java"

java -cp "$TMP_DIR" AndroidPolicyTests
