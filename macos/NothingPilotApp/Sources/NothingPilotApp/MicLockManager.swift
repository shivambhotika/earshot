import Foundation
import CoreAudio

/// Prevents macOS from switching the default microphone to Bluetooth HFP (16kHz mono),
/// which degrades Nothing/CMF earbud output audio quality during calls or voice steering.
public final class MicLockManager {
    public var isEnabled: Bool = true {
        didSet {
            if isEnabled { enforcePreferredMic() }
        }
    }

    public private(set) var lockedMicName: String?
    private var isListening = false

    public init() {}

    public func start() {
        guard !isListening else { return }
        isListening = true
        enforcePreferredMic()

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
        guard isEnabled else { return }
        guard let currentID = defaultInputDeviceID() else { return }
        let currentName = deviceName(currentID)
        if !isBluetoothDevice(currentID) {
            lockedMicName = currentName
            return
        }
        // Only override Bluetooth mic when it's a Nothing or CMF audio device (never hijack AirPods or other headsets!)
        let lower = currentName.lowercased()
        let isNothingOrCMF = lower.contains("nothing") || lower.contains("cmf") || lower.contains("ear (") || lower.contains("buds") || lower.contains("neckband")
        guard isNothingOrCMF else { return }

        if let preferred = findPreferredNonBluetoothInput() {
            setDefaultInputDevice(preferred)
            lockedMicName = deviceName(preferred)
        }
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
        // Prefer USB/External mic first, then Built-in MacBook mic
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
