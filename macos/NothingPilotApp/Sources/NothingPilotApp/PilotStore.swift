import Foundation
import SwiftUI
import Observation
import NothingProtocol

public enum CockpitTab: String, CaseIterable, Identifiable {
    case agents = "AGENTS"
    case nothingX = "NOTHING X"
    case audio = "AUDIO / AFK"

    public var id: String { rawValue }
}

public enum EarbudAudioMode: String, CaseIterable, Identifiable {
    case silent = "Silent"
    case earcons = "Earcons"
    case fullTTS = "TTS + Pinch"

    public var id: String { rawValue }
}

@MainActor
@Observable
public final class PilotStore {
    public var deviceState = NothingDeviceState()
    public var isExpanded = false
    public var selectedTab: CockpitTab = .nothingX
    public var useSimulator = false

    // Desktop enhancements
    public var micLockEnabled = true {
        didSet { micLock.isEnabled = micLockEnabled }
    }
    public var lockedMicName: String {
        micLock.lockedMicName ?? "MacBook Mic"
    }

    // Audio / Agent UX settings (wired in Issues #3 & #4)
    public var audioMode: EarbudAudioMode = .fullTTS
    public var spatialEarconsEnabled = true
    public var physicalANCTapEnabled = true

    private var client: NothingDeviceClient
    private let micLock = MicLockManager()

    public init(useSimulator: Bool = false) {
        self.useSimulator = useSimulator
        if useSimulator {
            self.client = NothingDeviceClient(transport: MockNothingTransport(deviceName: "CMF Buds"))
        } else {
            self.client = NothingDeviceClient(transport: IOBluetoothRFCOMMTransport())
        }
        bindClient()
        micLock.start()
        client.start()
    }

    public func toggleSimulator(_ enabled: Bool) {
        guard enabled != useSimulator else { return }
        useSimulator = enabled
        client.stop()
        if enabled {
            client = NothingDeviceClient(transport: MockNothingTransport(deviceName: "CMF Buds"))
        } else {
            client = NothingDeviceClient(transport: IOBluetoothRFCOMMTransport())
        }
        bindClient()
        client.start()
    }

    public func reconnect() {
        client.reconnect()
    }

    public func setNoiseMode(_ mode: NoiseControlMode, strength: ANCStrength = .high) {
        client.setNoiseMode(mode, strength: strength)
    }

    public func triggerANCTap() {
        client.triggerANCTap(duration: 1.5)
    }

    public func setBass(enabled: Bool, level: Int) {
        client.setBass(enabled: enabled, level: level)
    }

    public func setEQPreset(id: UInt8) {
        client.setEQPreset(id: id)
    }

    public func setInEarDetection(_ enabled: Bool) {
        client.setInEarDetection(enabled)
    }

    public func setLowLatency(_ enabled: Bool) {
        client.setLowLatency(enabled)
    }

    public func ring(side: RingSide, on: Bool) {
        client.ring(side: side, on: on)
    }

    public func cycleNoiseMode() {
        let current = deviceState.noiseControl?.mode ?? .off
        switch current {
        case .anc: setNoiseMode(.transparency)
        case .transparency: setNoiseMode(.off)
        case .off: setNoiseMode(.anc, strength: .high)
        }
    }

    private func bindClient() {
        client.onStateChange = { [weak self] newState in
            Task { @MainActor [weak self] in
                self?.deviceState = newState
            }
        }
    }
}
