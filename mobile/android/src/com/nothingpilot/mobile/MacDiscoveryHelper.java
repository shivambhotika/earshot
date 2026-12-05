package com.nothingpilot.mobile;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileReader;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.URL;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * S1, S4, S5 & Part 2.1: Proof-verified Mac rediscovery.
 * - S1: Rejects ANY host that does not return a valid `X-Pilot-Proof` signed with `k_mac_proof`.
 *       A rogue server returning HTTP 200 without a valid proof is NEVER saved.
 * - S4: Filters Bonjour `_nothingpilot._tcp.` strictly by anonymous `np-<8 hex>` ID before probing.
 * - S5: Replaces blind ARP scanning with the ordered `endpoints` list; keeps ARP probing ONLY
 *       when the phone itself is actively hosting a Wi-Fi Hotspot, and ONLY on its hotspot subnet.
 */
public final class MacDiscoveryHelper {
    public static final String SERVICE_TYPE = "_nothingpilot._tcp.";
    public static final String ACTION_MAC_HOST_UPDATED = "com.nothingpilot.mobile.MAC_HOST_UPDATED";

    public static List<String> parseArpNeighbors(String arpContent) {
        return parseArpNeighborsForSubnet(arpContent, null);
    }

    public static List<String> parseArpNeighborsForSubnet(String arpContent, String requiredPrefix) {
        Set<String> ips = new LinkedHashSet<>();
        if (arpContent == null || arpContent.isEmpty()) return new ArrayList<>();
        String[] lines = arpContent.split("\\r?\\n");
        for (int i = 1; i < lines.length; i++) {
            String[] cols = lines[i].trim().split("\\s+");
            if (cols.length < 4) continue;
            String ip = cols[0].trim();
            String mac = cols[3].trim();
            if ("00:00:00:00:00:00".equals(mac)) continue;
            if (!isPrivateLAN(ip)) continue;
            if (requiredPrefix != null && !requiredPrefix.isEmpty() && !ip.startsWith(requiredPrefix)) continue;
            ips.add(ip);
        }
        return new ArrayList<>(ips);
    }

    public static boolean isPrivateLAN(String ip) {
        if (ip == null) return false;
        if (ip.startsWith("192.168.") || ip.startsWith("10.")) return true;
        if (ip.startsWith("172.")) {
            String[] parts = ip.split("\\.");
            if (parts.length >= 2) {
                try {
                    int second = Integer.parseInt(parts[1]);
                    return second >= 16 && second <= 31;
                } catch (NumberFormatException ignored) {}
            }
        }
        return false;
    }

    /**
     * S5: Returns the `/24` subnet prefix (e.g. `192.168.43.`) ONLY if this phone is currently
     * hosting a local Wi-Fi Hotspot (`ap*`, `swlan*`, `wlan1`, `rndis*`), else `null`.
     */
    public static String activeHotspotSubnetPrefix() {
        try {
            for (NetworkInterface nif : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!nif.isUp() || nif.isLoopback()) continue;
                String name = nif.getName().toLowerCase();
                boolean isHotspotIface = name.startsWith("ap") || name.startsWith("swlan")
                        || name.equals("wlan1") || name.startsWith("rndis");
                if (!isHotspotIface) continue;
                for (InetAddress addr : Collections.list(nif.getInetAddresses())) {
                    String ip = addr.getHostAddress();
                    if (ip != null && !ip.contains(":") && isPrivateLAN(ip)) {
                        int lastDot = ip.lastIndexOf('.');
                        if (lastDot > 0) return ip.substring(0, lastDot + 1);
                    }
                }
            }
        } catch (Throwable ignored) {}
        return null;
    }

    public static String discoverMacHost(
            Context ctx,
            String activeKeyBase64,
            String masterKeyBase64,
            String deviceID,
            String currentHost,
            String fallbackHost,
            List<String> knownEndpoints
    ) {
        if (activeKeyBase64 == null || activeKeyBase64.isEmpty()) return null;

        // 1. Part 2.1: Try known endpoints list in order (LAN -> Tailscale), verifying S1 Mac proof on each
        if (knownEndpoints != null) {
            for (String ep : knownEndpoints) {
                if (ep == null || ep.isEmpty() || ep.equals(currentHost)) continue;
                if (probeCandidateWithProof(ctx, ep, activeKeyBase64, deviceID)) return ep;
            }
        }

        // 2. S4: Filtered Bonjour (_nothingpilot._tcp.) matching ONLY our anonymous `np-<8 hex>` ID
        String expectedBonjourID = null;
        try {
            expectedBonjourID = BridgeCryptoV2.bonjourInstanceName(
                    (masterKeyBase64 != null && !masterKeyBase64.isEmpty()) ? masterKeyBase64 : activeKeyBase64
            );
        } catch (Exception ignored) {}
        String viaNsd = discoverViaNsd(ctx, activeKeyBase64, deviceID, expectedBonjourID);
        if (viaNsd != null) return viaNsd;

        // 3. Fallback host (e.g. Tailscale MagicDNS / 100.x)
        if (fallbackHost != null && !fallbackHost.isEmpty() && !fallbackHost.equals(currentHost)) {
            if (probeCandidateWithProof(ctx, fallbackHost, activeKeyBase64, deviceID)) return fallbackHost;
        }

        // 4. S5: Hotspot-ONLY ARP probe (NEVER runs on public Wi-Fi!)
        String hotspotSubnet = activeHotspotSubnetPrefix();
        if (hotspotSubnet != null) {
            String arp = readProcNetArp();
            for (String ip : parseArpNeighborsForSubnet(arp, hotspotSubnet)) {
                String candidate = ip + ":47321";
                if (candidate.equals(currentHost)) continue;
                if (probeCandidateWithProof(ctx, candidate, activeKeyBase64, deviceID)) {
                    return candidate;
                }
            }
        }
        return null;
    }

    private static String discoverViaNsd(Context ctx, String activeKeyBase64, String deviceID, String expectedBonjourID) {
        NsdManager nsd = (NsdManager) ctx.getSystemService(Context.NSD_SERVICE);
        if (nsd == null) return null;

        WifiManager.MulticastLock lock = null;
        try {
            WifiManager wm = (WifiManager) ctx.getApplicationContext().getSystemService(Context.WIFI_SERVICE);
            if (wm != null) {
                lock = wm.createMulticastLock("NothingPilotNsd");
                lock.setReferenceCounted(false);
                lock.acquire();
            }
        } catch (Throwable ignored) {}

        AtomicReference<String> found = new AtomicReference<>(null);
        CountDownLatch latch = new CountDownLatch(1);
        NsdManager.DiscoveryListener listener = new NsdManager.DiscoveryListener() {
            @Override public void onDiscoveryStarted(String regType) {}
            @Override public void onDiscoveryStopped(String serviceType) {}
            @Override public void onStartDiscoveryFailed(String serviceType, int errorCode) { latch.countDown(); }
            @Override public void onStopDiscoveryFailed(String serviceType, int errorCode) {}
            @Override public void onServiceLost(NsdServiceInfo service) {}

            @Override
            public void onServiceFound(NsdServiceInfo service) {
                if (found.get() != null) return;
                // S4: Filter strictly by our anonymous Bonjour ID before resolving or probing!
                if (expectedBonjourID != null && !expectedBonjourID.equalsIgnoreCase(service.getServiceName())) {
                    return;
                }
                try {
                    nsd.resolveService(service, new NsdManager.ResolveListener() {
                        @Override public void onResolveFailed(NsdServiceInfo si, int errorCode) {}
                        @Override
                        public void onServiceResolved(NsdServiceInfo si) {
                            if (found.get() != null) return;
                            InetAddress host = si.getHost();
                            int port = si.getPort();
                            if (host == null || port <= 0) return;
                            String ip = host.getHostAddress();
                            if (ip == null || ip.contains(":")) return;
                            String candidate = ip + ":" + port;
                            if (probeCandidateWithProof(ctx, candidate, activeKeyBase64, deviceID)) {
                                found.compareAndSet(null, candidate);
                                latch.countDown();
                            }
                        }
                    });
                } catch (Throwable ignored) {}
            }
        };

        try {
            nsd.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener);
            latch.await(3200, TimeUnit.MILLISECONDS);
        } catch (Throwable ignored) {
        } finally {
            try { nsd.stopServiceDiscovery(listener); } catch (Throwable ignored) {}
            try { if (lock != null && lock.isHeld()) lock.release(); } catch (Throwable ignored) {}
        }
        return found.get();
    }

    /**
     * S1: Probes `GET /v1/state` with `X-Pilot-Proto: 2` + random `X-Pilot-Nonce`
     * and returns true ONLY if the server answers HTTP 200 with a valid `X-Pilot-Proof`
     * computed over `(nonce, 200, sha256(responseBody))` using `k_mac_proof`.
     */
    public static boolean probeCandidateWithProof(Context ctx, String hostAndPort, String activeKeyBase64, String deviceID) {
        String clientVer = ctx != null ? ("android/" + MainActivity.resolveVersionName(ctx)) : "android/0.2.4";
        return probeUrlWithProof(hostAndPort, activeKeyBase64, deviceID, clientVer);
    }

    public static boolean probeUrlWithProof(String hostAndPort, String activeKeyBase64, String deviceID, String clientHeader) {
        try {
            String base = hostAndPort.startsWith("http") ? hostAndPort : "http://" + hostAndPort;
            String signPath = "/v1/state";
            String ts = String.valueOf(System.currentTimeMillis() / 1000L);
            String nonce = BridgeCryptoV2.randomNonceBase64();
            BridgeCryptoV2.KeySchedule schedule = new BridgeCryptoV2.KeySchedule(activeKeyBase64);
            String sig = BridgeCryptoV2.signV2(schedule, "GET", signPath, ts, "app", "1", nonce, new byte[0]);

            HttpURLConnection conn = (HttpURLConnection) new URL(base + signPath).openConnection();
            conn.setRequestMethod("GET");
            conn.setConnectTimeout(1500);
            conn.setReadTimeout(1500);
            conn.setRequestProperty("X-Pilot-Proto", "2");
            conn.setRequestProperty("X-Pilot-Enc", "1");
            conn.setRequestProperty("X-Pilot-Channel", "app");
            conn.setRequestProperty("X-Pilot-Nonce", nonce);
            conn.setRequestProperty("X-Pilot-Ts", ts);
            conn.setRequestProperty("X-Pilot-Sig", sig);
            if (deviceID != null && !deviceID.isEmpty()) {
                conn.setRequestProperty("X-Pilot-Device", deviceID);
            }
            conn.setRequestProperty("X-Pilot-Client", clientHeader);

            int code = conn.getResponseCode();
            if (code != 200) {
                conn.disconnect();
                return false;
            }
            String proof = conn.getHeaderField("X-Pilot-Proof");
            ByteArrayOutputStream baos = new ByteArrayOutputStream();
            try (InputStream is = conn.getInputStream()) {
                byte[] buf = new byte[4096];
                int n;
                while ((n = is.read(buf)) > 0) baos.write(buf, 0, n);
            }
            conn.disconnect();
            // S1: Reject ANY 200 without a valid Mac proof!
            return BridgeCryptoV2.verifyMacProof(schedule, nonce, 200, baos.toByteArray(), proof);
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static String readProcNetArp() {
        File f = new File("/proc/net/arp");
        if (!f.exists() || !f.canRead()) return "";
        StringBuilder sb = new StringBuilder();
        try (BufferedReader br = new BufferedReader(new FileReader(f))) {
            String line;
            while ((line = br.readLine()) != null) {
                sb.append(line).append('\n');
            }
        } catch (Throwable ignored) {}
        return sb.toString();
    }
}
