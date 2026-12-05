package com.nothingpilot.mobile;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;

/**
 * Part 2.6: Pure, unit-testable Multi-Mac Registry ("Two Macs, One Phone").
 * Persisted encrypted inside KeystoreSecretStore ("paired_macs_blob").
 */
public final class PairedMacPolicy {
    public static final int MAX_MACS = 6;

    public static final class MacEntry {
        public final String id;
        public final String name;
        public final String host;
        public final String pairingKey;
        public final String deviceId;
        public final String deviceKey;

        public MacEntry(String id, String name, String host, String pairingKey, String deviceId, String deviceKey) {
            this.id = id == null ? "" : id;
            this.name = (name == null || name.isEmpty()) ? (host == null ? "Mac" : host) : name;
            this.host = host == null ? "" : host;
            this.pairingKey = pairingKey == null ? "" : pairingKey;
            this.deviceId = deviceId == null ? "" : deviceId;
            this.deviceKey = deviceKey == null ? "" : deviceKey;
        }
    }

    public static final class RegistryState {
        public final List<MacEntry> macs;
        public final String activeId;

        public RegistryState(List<MacEntry> macs, String activeId) {
            this.macs = macs;
            this.activeId = activeId == null ? "" : activeId;
        }

        public MacEntry active() {
            for (MacEntry m : macs) {
                if (m.id.equals(activeId)) return m;
            }
            return macs.isEmpty() ? null : macs.get(0);
        }
    }

    private PairedMacPolicy() {}

    public static String macIdForKey(String pairingKey) {
        try {
            return BridgeCryptoV2.bonjourInstanceName(pairingKey);
        } catch (Exception e) {
            return "mac-" + Math.abs((pairingKey == null ? "" : pairingKey).hashCode());
        }
    }

    public static RegistryState upsert(RegistryState current, MacEntry entry) {
        List<MacEntry> next = new ArrayList<>();
        next.add(entry);
        if (current != null) {
            for (MacEntry m : current.macs) {
                if (!m.id.equals(entry.id) && !m.host.equals(entry.host)) {
                    next.add(m);
                }
            }
        }
        while (next.size() > MAX_MACS) {
            next.remove(next.size() - 1);
        }
        return new RegistryState(next, entry.id);
    }

    public static RegistryState switchNext(RegistryState current) {
        if (current == null || current.macs.size() < 2) return current;
        int idx = 0;
        for (int i = 0; i < current.macs.size(); i++) {
            if (current.macs.get(i).id.equals(current.activeId)) {
                idx = i;
                break;
            }
        }
        String nextId = current.macs.get((idx + 1) % current.macs.size()).id;
        return new RegistryState(new ArrayList<>(current.macs), nextId);
    }

    public static RegistryState remove(RegistryState current, String id) {
        if (current == null) return new RegistryState(new ArrayList<>(), "");
        List<MacEntry> next = new ArrayList<>();
        for (MacEntry m : current.macs) {
            if (!m.id.equals(id)) next.add(m);
        }
        String nextActive = next.isEmpty() ? "" : next.get(0).id;
        return new RegistryState(next, nextActive);
    }

    public static String formatNotificationTitle(String agent, String repo, String riskUpper, String macName, int pairedMacCount) {
        String base = agent + " · " + repo + " [" + riskUpper + "]";
        if (pairedMacCount >= 2 && macName != null && !macName.trim().isEmpty()) {
            return "[" + macName.trim() + "] " + base;
        }
        return base;
    }

    private static String b64(String s) {
        return Base64.getUrlEncoder().withoutPadding().encodeToString((s == null ? "" : s).getBytes(StandardCharsets.UTF_8));
    }

    private static String unb64(String s) {
        if (s == null || s.isEmpty()) return "";
        return new String(Base64.getUrlDecoder().decode(s), StandardCharsets.UTF_8);
    }

    public static String encode(RegistryState state) {
        if (state == null || state.macs.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        sb.append("v1|").append(b64(state.activeId));
        for (MacEntry m : state.macs) {
            sb.append("\n")
                    .append(b64(m.id)).append("|")
                    .append(b64(m.name)).append("|")
                    .append(b64(m.host)).append("|")
                    .append(b64(m.pairingKey)).append("|")
                    .append(b64(m.deviceId)).append("|")
                    .append(b64(m.deviceKey));
        }
        return sb.toString();
    }

    public static RegistryState decode(String raw) {
        List<MacEntry> list = new ArrayList<>();
        if (raw == null || raw.trim().isEmpty()) return new RegistryState(list, "");
        String[] lines = raw.trim().split("\n");
        if (lines.length == 0 || !lines[0].startsWith("v1|")) return new RegistryState(list, "");
        String activeId = "";
        try {
            String[] head = lines[0].split("\\|", -1);
            if (head.length >= 2) activeId = unb64(head[1]);
            for (int i = 1; i < lines.length; i++) {
                String[] p = lines[i].split("\\|", -1);
                if (p.length >= 6) {
                    list.add(new MacEntry(unb64(p[0]), unb64(p[1]), unb64(p[2]), unb64(p[3]), unb64(p[4]), unb64(p[5])));
                }
            }
        } catch (Exception ignored) {}
        return new RegistryState(list, activeId);
    }
}
