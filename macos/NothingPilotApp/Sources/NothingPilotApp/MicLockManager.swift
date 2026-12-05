import Foundation
import CoreAudio
import AudioEngine

/// Tester Fix #1: Prevents macOS from switching the default microphone to Bluetooth HFP (16kHz mono)
/// ONLY when:
/// 1. User explicitly enabled Mic Lock (`isEnabled == true`; defaults to `false`!).
/// 2. Default input changed within 5 seconds of Nothing/CMF buds connecting (`MicLockPolicy`).
/// 3. The Bluetooth input device matches the connected Nothing/CMF device's BT address (never generic "buds").
/// 4. No app currently holds an active input stream (`kAudioDevicePropertyDeviceIsRunningSomewhere == 0`).
/// 5. User can click UNDO in the 3-second notch chip, which restores the buds mic and pauses until reconnect.
public final class MicLockManager {
    public var isEnabled: Bool = false

    public private(set) var lockedMicName: String?
    public var onMicOverridden: ((_ newMicName: String, _ overriddenBudsName: String) -> Void)?

    private var connectedBudsAddress: String?
    private var budsConnectedAt: Date?
    private var userUndidThisConnection: Bool = false
    private var lastOverriddenDeviceID: AudioDeviceID?
    private var isListening = false

    public init() {}

    public func notifyNothingBudsConnected(bluetoothAddress: String?) {
        connectedBudsAddress = bluetoothAddress
        budsConnectedAt = Date()
        userUndidThisConnection = false
    }

    public func notifyNothingBudsDisconnected(bluetoothAddress: String?) {
        connectedBudsAddress = nil
        budsConnectedAt = nil
        userUndidThisConnection = false
    }

    public func undoLastOverride() {
        userUndidThisConnection = true
        if let prev = lastOverriddenDeviceID {
            setDefaultInputDevice(prev)
            lockedMicName = deviceName(prev)
            lastOverriddenDeviceID = nil
        }
    }

    public func start() {
        guard !isListening else { return }
        isListening = true

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            { _, _, _, clientData in
                guard let clientData else { return noErr }
                let manager = Unmanaged<MicLockManager>.fromOpaque(clientData).takeUnretainedValue()
                if manager.isEnabled {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        manager.enforcePreferredMic()
                    }
                }
                return noErr
            },
            selfPtr
        )
    }

    public func enforcePreferredMic() {
        guard let currentID = defaultInputDeviceID() else { return }
        let currentName = deviceName(currentID)
        if !isBluetoothDevice(currentID) {
            lockedMicName = currentName
            return
        }

        let inputAddr = extractBTAddressFromUID(deviceUID(currentID))
        let sinceConnect = budsConnectedAt.map { Date().timeIntervalSince($0) } ?? 999
        let inputRunning = isDeviceRunningSomewhere(currentID)
        guard MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: isEnabled,
            connectedNothingBudsAddress: connectedBudsAddress,
            currentInputAddress: inputAddr,
            secondsSinceBudsConnected: sinceConnect,
            budsInputRunningSomewhere: inputRunning,
            isCallActive: inputRunning,
            userUndidThisConnection: userUndidThisConnection
        ) else {
            return
        }

        if let preferred = findPreferredNonBluetoothInput() {
            lastOverriddenDeviceID = currentID
            setDefaultInputDevice(preferred)
            let newName = deviceName(preferred)
            lockedMicName = newName
            onMicOverridden?(newName, currentName)
        }
    }

    private func extractBTAddressFromUID(_ uid: String?) -> String? {
        guard let uid else { return nil }
        // CoreAudio Bluetooth UIDs look like "AA-BB-CC-DD-EE-FF:input" or "aa:bb:cc:dd:ee:ff"
        let prefix = uid.split(separator: ":").first.map(String.init) ?? uid
        if let norm = MicLockPolicy.normalizeAddress(prefix) { return norm }
        return MicLockPolicy.normalizeAddress(uid)
    }

    private func isDeviceRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    private func deviceUID(_ deviceID: AudioDeviceID) -> String? {
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid)
        guard status == noErr, let cfUID = uid?.takeRetainedValue() else { return nil }
        return cfUID as String
    }

    private func defaultInputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : nil
    }

    private func setDefaultInputDevice(_ deviceID: AudioDeviceID) {
        var id = deviceID
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, size, &id)
    }

    private func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    private func hasInputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr else { return false }
        return size > 0
    }

    private func transportType(_ deviceID: AudioDeviceID) -> UInt32 {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport)
        return transport
    }

    private func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        let t = transportType(deviceID)
        return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
    }

    private func findPreferredNonBluetoothInput() -> AudioDeviceID? {
        let candidates = allDeviceIDs().filter { hasInputStreams($0) && !isBluetoothDevice($0) }
        if let usb = candidates.first(where: { transportType($0) == kAudioDeviceTransportTypeUSB }) {
            return usb
        }
        if let builtIn = candidates.first(where: { transportType($0) == kAudioDeviceTransportTypeBuiltIn }) {
            return builtIn
        }
        return candidates.first
    }

    private func deviceName(_ deviceID: AudioDeviceID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name)
        guard status == noErr, let cfName = name?.takeRetainedValue() else { return "System Mic" }
        return cfName as String
    }
}
