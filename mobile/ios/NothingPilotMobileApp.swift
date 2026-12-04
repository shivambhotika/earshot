#if os(iOS)
import SwiftUI
import AVFoundation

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

@MainActor
final class MobilePilotStore: ObservableObject {
    @Published var macHost: String = UserDefaults.standard.string(forKey: "np_mac_host") ?? "192.168.0.8:47321"
    @Published var approvals: [MobileApproval] = []
    @Published var sessions: [MobileSession] = []
    @Published var isConnected = false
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

    func saveHost(_ host: String) {
        macHost = host
        UserDefaults.standard.set(host, forKey: "np_mac_host")
        poll()
    }

    func poll() {
        guard let url = URL(string: "http://\(macHost)/v1/state") else { return }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let snap = try JSONDecoder().decode(MobileSnapshot.self, from: data)
                self.approvals = snap.pendingApprovals
                self.sessions = snap.sessions
                self.isConnected = true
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
        guard let url = URL(string: "http://\(macHost)/v1/approvals/\(id)/decide") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any?] = [
            "resolution": allow ? "allow" : "deny",
            "steerMessage": steer,
            "decidedBy": "iphone"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body.compactMapValues { $0 })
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
                    // Top Host + Actions
                    HStack {
                        Circle()
                            .fill(store.isConnected ? Color(red: 0.29, green: 0.62, blue: 0.36) : accentRed)
                            .frame(width: 8, height: 8)
                        TextField("192.168.0.8:47321", text: $store.macHost)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(textDisplay)
                            .onSubmit { store.saveHost(store.macHost) }
                        Button(store.isDark ? "LIGHT" : "DARK") { store.isDark.toggle() }
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }
                    .padding(12)
                    .background(surface)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(border, lineWidth: 1))

                    // Asymmetric Hero
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("PENDING APPROVALS")
                                .font(.system(size: 11, design: .monospaced))
                                .tracking(1.0)
                                .foregroundStyle(textSecondary)
                            Text(String(format: "%02d", store.approvals.count))
                                .font(.system(size: 64, weight: .light, design: .monospaced))
                                .foregroundStyle(store.approvals.isEmpty ? textDisplay : accentRed)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(store.isConnected ? "MAC LINKED" : "OFFLINE")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(store.isConnected ? textDisplay : accentRed)
                            Text("\(store.sessions.count) SESSIONS")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                    }

                    // Approvals
                    if store.approvals.isEmpty {
                        Text("[NO PENDING APPROVALS — AGENTS CLEAR]")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    } else {
                        ForEach(store.approvals) { item in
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
                                HStack(spacing: 10) {
                                    Button("DENY") { store.decide(id: item.id, allow: false) }
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(accentRed)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .overlay(Capsule().stroke(accentRed, lineWidth: 1))
                                    Button("APPROVE") { store.decide(id: item.id, allow: true) }
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(bg)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(Capsule().fill(textDisplay))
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
        }
    }
}
#endif
