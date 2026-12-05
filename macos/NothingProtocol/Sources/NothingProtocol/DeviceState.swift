import Foundation

public enum ConnectionStatus: Equatable, Sendable {
    case disconnected
    case scanning
    case connected(deviceName: String, address: String)
    case contention(deviceName: String, message: String)
}

/// Complete live snapshot of a connected Nothing / CMF audio device.
public struct NothingDeviceState: Equatable, Sendable {
    public var connection: ConnectionStatus = .disconnected
    public var capabilities: DeviceCapabilities?
    public var firmwareVersion: String?
    public var battery: BatteryStatus = BatteryStatus()
    public var noiseControl: NoiseControlState?
    public var bass: BassEnhanceState?
    public var eqPresetID: UInt8?
    public var customEQ: CustomEQBands = CustomEQBands()
    public var inEarDetectionEnabled: Bool?
    public var lowLatencyEnabled: Bool?
    public var spatialAudio: SpatialAudioMode?
    public var dualConnectionEnabled: Bool?
    /// In-memory only: never logged, never persisted, never sent to phone.
    public var dualDevices: [DualDeviceEntry] = []
    public var gestures: [GestureRecord] = []
    public var wearing: WearStatus?

    public init() {}

    public var isConnected: Bool {
        if case .connected = connection { return true }
        return false
    }

    public var deviceName: String? {
        switch connection {
        case .connected(let name, _): return name
        case .contention(let name, _): return name
        default: return nil
        }
    }
}
