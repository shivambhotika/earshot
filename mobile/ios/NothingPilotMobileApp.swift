#if os(iOS)
import SwiftUI
import AVFoundation
import CryptoKit

/// Nothing Pilot — Native iOS AFK Companion App (SwiftUI + Nothing Design System v3.0)
/// Open in Xcode (iOS 17+ target) to run directly on your personal iPhone.
@main
struct NothingPilotMobileApp: App {
    var body: some Scene {
        WindowGroup {
            MobileCockpitView()
        }
    }
}

struct MobileApproval: Identifiable, Codable {
    let id: String
    let agentName: String
    let repoName: String
    let rawCommand: String
    let humanizedSummary: String
    let riskTier: String
}

struct MobileSession: Identifiable, Codable {
    let id: String
    let agentName: String
    let repoName: String
    let status: String
    let lastSummary: String
}

struct MobileSnapshot: Codable {
    let sessions: [MobileSession]
    let pendingApprovals: [MobileApproval]
}

import Security

private enum PilotKeychain {
    static let service = "com.nothingpilot.mobile"
    static let account = "pairing_key"

    static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        // One-time migration from legacy UserDefaults
        if let legacy = UserDefaults.standard.string(forKey: "np_pairing_key"), !legacy.isEmpty {
            save(legacy)
            UserDefaults.standard.removeObject(forKey: "np_pairing_key")
            return legacy
        }
        return ""
    }

    static func save(_ value: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty, let data = value.data(using: .utf8) else { return }
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }
}

@MainActor
final class MobilePilotStore: ObservableObject {
    @Published var macHost: String = UserDefaults.standard.string(forKey: "np_mac_host") ?? ""
    @Published var pairingKey: String = PilotKeychain.load()
    @Published var approvals: [MobileApproval] = []
    @Published var sessions: [MobileSession] = []
    @Published var isConnected = false
    @Published var authError: String? = nil
    @Published var isDark = true
    @Published var ttsEnabled = true
    @Published var showScanner = false

    private let synth = AVSpeechSynthesizer()
    private var spokenIDs = Set<String>()
    private var timer: Timer?

    func startPolling() {
        poll()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.poll() }
        }
    }

    func savePairing(host: String, key: String) {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .split(separator: "/").first.map(String.init) ?? host
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        macHost = trimmedHost
        pairingKey = trimmedKey
        UserDefaults.standard.set(trimmedHost, forKey: "np_mac_host")
        PilotKeychain.save(trimmedKey)
        authError = nil
        poll()
    }

    func handleIncomingURL(_ url: URL) {
        var host = macHost
        var key = pairingKey
        if let h = url.host, !h.isEmpty, url.scheme == "http" || url.scheme == "https" {
            host = url.port.map { "\(h):\($0)" } ?? h
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            if let qHost = comps.queryItems?.first(where: { $0.name == "host" })?.value {
                let qPort = comps.queryItems?.first(where: { $0.name == "port" })?.value ?? "47321"
                host = qHost.contains(":") ? qHost : "\(qHost):\(qPort)"
            }
            if let frag = comps.fragment {
                for part in frag.split(separator: "&") {
                    let kv = part.split(separator: "=", maxSplits: 1)
                    if kv.count == 2, kv[0] == "key" {
                        key = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                    }
                }
            }
        }
        savePairing(host: host, key: key)
    }

    private func signedRequest(method: String, path: String, body: Data? = nil) -> URLRequest? {
        guard !pairingKey.isEmpty,
              let url = URL(string: "http://\(macHost)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        let ts = String(Int(Date().timeIntervalSince1970))
        let bodyStr = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let canonical = "\(method.uppercased())\(path)\(ts)\(bodyStr)"
        let keyData = SymmetricKey(data: Data(pairingKey.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: keyData)
        let sigHex = mac.map { String(format: "%02x", $0) }.joined()
        req.setValue(ts, forHTTPHeaderField: "X-Pilot-Ts")
        req.setValue(sigHex, forHTTPHeaderField: "X-Pilot-Sig")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    func poll() {
        guard let req = signedRequest(method: "GET", path: "/v1/state") else {
            self.isConnected = false
            self.authError = pairingKey.isEmpty ? "Enter pairing key from Mac" : nil
            return
        }
        Task {
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 401 || http.statusCode == 403 {
                    self.isConnected = false
                    self.authError = "Pairing key rejected"
                    return
                }
                let snap = try JSONDecoder().decode(MobileSnapshot.self, from: data)
                self.approvals = snap.pendingApprovals
                self.sessions = snap.sessions
                self.isConnected = true
                self.authError = nil
                for item in snap.pendingApprovals where !spokenIDs.contains(item.id) {
                    spokenIDs.insert(item.id)
                    if ttsEnabled {
                        let utter = AVSpeechUtterance(string: item.humanizedSummary)
                        synth.speak(utter)
                    }
                }
            } catch {
                self.isConnected = false
            }
        }
    }

    func decide(id: String, allow: Bool, steer: String? = nil) {
        let trimmedSteer = steer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSteer = trimmedSteer != nil && !(trimmedSteer!.isEmpty)
        let bodyDict: [String: Any] = [
            "resolution": (allow && !isSteer) ? "allow" : "deny",
            "decidedBy": "iphone"
        ].merging(isSteer ? ["steerMessage": trimmedSteer!] : [:]) { _, new in new }
        guard let body = try? JSONSerialization.data(withJSONObject: bodyDict),
              let req = signedRequest(method: "POST", path: "/v1/approvals/\(id)/decide", body: body) else { return }
        Task {
            _ = try? await URLSession.shared.data(for: req)
            poll()
        }
    }
}

struct MobileCockpitView: View {
    @StateObject private var store = MobilePilotStore()
    @State private var steerNotes: [String: String] = [:]

    var bg: Color { store.isDark ? .black : Color(red: 0.96, green: 0.96, blue: 0.96) }
    var surface: Color { store.isDark ? Color(red: 0.07, green: 0.07, blue: 0.07) : .white }
    var textDisplay: Color { store.isDark ? .white : .black }
    var textSecondary: Color { store.isDark ? Color(white: 0.6) : Color(white: 0.4) }
    var border: Color { store.isDark ? Color(white: 0.18) : Color(white: 0.85) }
    let accentRed = Color(red: 0.843, green: 0.098, blue: 0.129)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    HStack {
                        Circle()
                            .fill(store.isConnected ? Color(red: 0.29, green: 0.62, blue: 0.36) : accentRed)
                            .frame(width: 8, height: 8)
                        Text("PILOT")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .tracking(1.5)
                            .foregroundStyle(textDisplay)
                        Spacer()
                        Button(store.ttsEnabled ? "VOICE ON" : "VOICE OFF") { store.ttsEnabled.toggle() }
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(textSecondary)
                        Button(store.isDark ? "DARK" : "LIGHT") { store.isDark.toggle() }
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }

                    // Pairing Card (host + key)
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("mac-ip:47321 or mac.ts.net", text: $store.macHost)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(textDisplay)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { store.savePairing(host: store.macHost, key: store.pairingKey) }
                        SecureField("Pairing key", text: $store.pairingKey)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(textDisplay)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { store.savePairing(host: store.macHost, key: store.pairingKey) }
                        if let err = store.authError {
                            Text(err.uppercased())
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(accentRed)
                        }
                    }
                    .padding(12)
                    .background(surface)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(border, lineWidth: 1))

                    // Asymmetric Hero
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("PENDING")
                                .font(.system(size: 11, design: .monospaced))
                                .tracking(1.0)
                                .foregroundStyle(textSecondary)
                            Text(String(format: "%02d", store.approvals.count))
                                .font(.system(size: 64, weight: .light, design: .monospaced))
                                .foregroundStyle(store.approvals.isEmpty ? textDisplay : accentRed)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(store.isConnected ? "LINKED" : "OFFLINE")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(store.isConnected ? textDisplay : accentRed)
                            Text("\(store.sessions.count) AGENTS")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                    }

                    // Approvals
                    if store.approvals.isEmpty {
                        Text(store.sessions.isEmpty ? "[NO AGENTS RUNNING]" : "[ALL CLEAR]")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    } else {
                        ForEach(store.approvals) { item in
                            let highRisk = item.riskTier == "elevated" || item.riskTier == "critical"
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("\(item.agentName.uppercased()) // \(item.repoName.uppercased())")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(textSecondary)
                                    Spacer()
                                    Text(item.riskTier.uppercased())
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(item.riskTier == "critical" ? accentRed : textDisplay)
                                }
                                Text(item.humanizedSummary)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(textDisplay)
                                Text(item.rawCommand)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(textDisplay)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(bg)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, lineWidth: 1))
                                TextField("Tell the agent what to do instead", text: Binding(
                                    get: { steerNotes[item.id] ?? "" },
                                    set: { steerNotes[item.id] = $0 }
                                ))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(textDisplay)
                                .padding(8)
                                .background(bg)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, lineWidth: 1))
                                .onSubmit {
                                    let note = steerNotes[item.id] ?? ""
                                    if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        store.decide(id: item.id, allow: false, steer: note)
                                        steerNotes[item.id] = ""
                                    }
                                }
                                HStack(spacing: 10) {
                                    Button("DENY") {
                                        store.decide(id: item.id, allow: false, steer: steerNotes[item.id])
                                    }
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(accentRed)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .overlay(Capsule().stroke(accentRed, lineWidth: 1))

                                    if highRisk {
                                        Text("HOLD TO APPROVE")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(bg)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                            .background(Capsule().fill(accentRed))
                                            .onLongPressGesture(minimumDuration: 1.5) {
                                                store.decide(id: item.id, allow: true)
                                            }
                                    } else {
                                        Button("APPROVE") { store.decide(id: item.id, allow: true) }
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(bg)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                            .background(Capsule().fill(textDisplay))
                                    }
                                }
                            }
                            .padding(16)
                            .background(surface)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(item.riskTier == "critical" ? accentRed : border, lineWidth: 1))
                        }
                    }
                }
                .padding(20)
            }
            .background(bg.ignoresSafeArea())
            .onAppear { store.startPolling() }
            .onOpenURL { url in store.handleIncomingURL(url) }
        }
    }
}
#endif
