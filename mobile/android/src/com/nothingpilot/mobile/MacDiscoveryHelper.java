package com.nothingpilot.mobile;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.URL;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Zero-cloud Mac auto-rediscovery across Wi-Fi network changes and Personal Hotspots.
 * 1. Discovers `_nothingpilot._tcp.` via Android NsdManager (Bonjour/mDNS).
 * 2. Falls back to Hotspot ARP peers (`/proc/net/arp`) + optional Tailscale fallback host.
 * 3. Every candidate is verified with the existing HMAC `pairing_key` before switching `mac_host`,
 *    so it can NEVER connect to anyone else's Mac.
 */
public final class MacDiscoveryHelper {
    public static final String SERVICE_TYPE = "_nothingpilot._tcp.";
    public static final String ACTION_MAC_HOST_UPDATED = "com.nothingpilot.mobile.MAC_HOST_UPDATED";

    /**
     * Pure parser for `/proc/net/arp` (unit-tested in AndroidPolicyTests).
     * Returns unique private LAN IPv4 addresses with non-zero hardware addresses.
     */
    public static List<String> parseArpNeighbors(String arpContent) {
        Set<String> ips = new LinkedHashSet<>();
        if (arpContent == null || arpContent.isEmpty()) return new ArrayList<>();
        String[] lines = arpContent.split("\\r?\\n");
        for (int i = 1; i < lines.length; i++) {
            String[] cols = lines[i].trim().split("\\s+");
            if (cols.length < 4) continue;
            String ip = cols[0].trim();
            String mac = cols[3].trim();
            if ("00:00:00:00:00:00".equals(mac)) continue;
            if (isPrivateLAN(ip)) {
                ips.add(ip);
            }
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

    public static String discoverMacHost(Context ctx, String pairingKey, String currentHost, String fallbackHost) {
        if (pairingKey == null || pairingKey.isEmpty()) return null;

        // 1. Try mDNS / Bonjour (_nothingpilot._tcp.) first — works across any Wi-Fi switch or Hotspot with multicast
        String viaNsd = discoverViaNsd(ctx, pairingKey);
        if (viaNsd != null) return viaNsd;

        // 2. Try saved fallback host (e.g. Tailscale 100.x) if different from current
        if (fallbackHost != null && !fallbackHost.isEmpty() && !fallbackHost.equals(currentHost)) {
            if (probeCandidate(ctx, fallbackHost, pairingKey)) return fallbackHost;
        }

        // 3. Hotspot fallback: probe active peers from /proc/net/arp on port 47321
        String arp = readProcNetArp();
        for (String ip : parseArpNeighbors(arp)) {
            String candidate = ip + ":47321";
            if (candidate.equals(currentHost)) continue;
            if (probeCandidate(ctx, candidate, pairingKey)) {
                return candidate;
            }
        }
        return null;
    }

    private static String discoverViaNsd(Context ctx, String pairingKey) {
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
                            if (ip == null || ip.contains(":")) return; // prefer IPv4
                            String candidate = ip + ":" + port;
                            if (probeCandidate(ctx, candidate, pairingKey)) {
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

    private static boolean probeCandidate(Context ctx, String hostAndPort, String pairingKey) {
        try {
            String base = hostAndPort.startsWith("http") ? hostAndPort : "http://" + hostAndPort;
            String signPath = "/v1/state";
            String ts = String.valueOf(System.currentTimeMillis() / 1000L);
            String sig = PilotWatcherService.hmacSha256Hex(pairingKey, "GET" + signPath + ts);

            HttpURLConnection conn = (HttpURLConnection) new URL(base + signPath).openConnection();
            conn.setRequestMethod("GET");
            conn.setConnectTimeout(1500);
            conn.setReadTimeout(1500);
            conn.setRequestProperty("X-Pilot-Ts", ts);
            conn.setRequestProperty("X-Pilot-Sig", sig);
            conn.setRequestProperty("X-Pilot-Client", "android/" + MainActivity.resolveVersionName(ctx));
            int code = conn.getResponseCode();
            conn.disconnect();
            return code == 200;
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
