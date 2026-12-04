#if os(iOS)
import SwiftUI
import ActivityKit

/// iOS Dynamic Island & Lock Screen Live Activity blueprint following Nothing Design System v3.0.
public struct PilotAgentAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var activeAgents: Int
        public var pendingApprovals: Int
        public var headline: String
        public var isHighRisk: Bool
    }

    public var macHostName: String
}

public struct PilotLiveActivityView: View {
    public let state: PilotAgentAttributes.ContentState

    public var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("NOTHING PILOT // AFK")
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .tracking(1.0)
                    .foregroundStyle(Color(red: 0.6, green: 0.6, blue: 0.6))
                Text(state.headline)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Spacer()
            Text(String(format: "%02d", state.pendingApprovals))
                .font(.system(size: 32, weight: .bold, design: .monospaced))
                .foregroundStyle(state.pendingApprovals > 0 ? Color(red: 0.843, green: 0.098, blue: 0.129) : .white)
        }
        .padding(16)
        .background(Color.black)
    }
}
#endif
