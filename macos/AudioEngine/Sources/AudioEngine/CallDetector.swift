import Foundation
import CoreAudio
import AppKit

/// Detects active macOS calls AND whether the current macOS audio output is Bluetooth earbuds/headphones.
public enum CallDetector {
    /// Known conferencing / call app bundle IDs and name substrings.
    public static let knownCallBundleIDs: Set<String> = [
        "us.zoom.xos",
        "com.microsoft.teams",
        "com.microsoft.teams2",
        "com.tinyspeck.slackmacgap",
        "com.apple.FaceTime",
        "com.cisco.webexmeetingsapp",
        "com.hnc.Discord",
        "net.whatsapp.WhatsApp",
        "com.skype.skype"
    ]

    public static let knownCallAppNames: [String] = [
        "zoom.us", "microsoft teams", "slack", "facetime", "webex", "discord", "whatsapp", "google meet"
    ]

    /// Pure, unit-testable call classification:
    /// Only returns `true` when the mic is running AND (a known call app is running OR Bluetooth HFP input is active OR a Meet tab is active).
    /// Dictation tools like Wispr Flow or macOS Dictation do NOT trigger false call muting.
    public static func evaluateIsInCall(
        micRunning: Bool,
        runningBundleIDs: Set<String>,
        runningAppNames: [String],
        isBluetoothInputActive: Bool,
        hasMeetTab: Bool = false
    ) -> Bool {
        guard micRunning else { return false }
        if isBluetoothInputActive || hasMeetTab { return true }
        if !runningBundleIDs.isDisjoint(with: knownCallBundleIDs) { return true }
        let lowerNames = runningAppNames.map { $0.lowercased() }
        for known in knownCallAppNames {
            if lowerNames.contains(where: { $0.contains(known) }) {
                return true
            }
        }
        return false
    }

    /// Returns `true` if macOS's current default audio output device is a Bluetooth device (e.g., CMF Buds / Nothing Ear).
    public static func isBluetoothAudioOutputActive() -> Bool {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &outAddr, 0, nil, &size, &deviceID) == noErr else {
            return false
        }
        return isBluetoothDevice(deviceID)
    }

    /// Returns `true` if macOS's current default audio input device is a Bluetooth HFP microphone.
    public static func isBluetoothInputActive() -> Bool {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var inAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &inAddr, 0, nil, &size, &deviceID) == noErr else {
            return false
        }
        return isBluetoothDevice(deviceID) && isInputRunning(deviceID)
    }

    public static func isMicrophoneActiveInCall(excludingOwnVoiceListening: Bool = false) -> Bool {
        if excludingOwnVoiceListening { return false }
        let micRunning = isAnyInputRunning()
        guard micRunning else { return false }
        let apps = NSWorkspace.shared.runningApplications
        let bundleIDs = Set(apps.compactMap(\.bundleIdentifier))
        let names = apps.compactMap(\.localizedName)
        return evaluateIsInCall(
            micRunning: micRunning,
            runningBundleIDs: bundleIDs,
            runningAppNames: names,
            isBluetoothInputActive: isBluetoothInputActive(),
            hasMeetTab: false
        )
    }

    private static func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &tAddr, 0, nil, &tSize, &transport) == noErr else {
            return false
        }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func isInputRunning(_ deviceID: AudioDeviceID) -> Bool {
        var running: UInt32 = 0
        var runSize = UInt32(MemoryLayout<UInt32>.size)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectGetPropertyData(deviceID, &runAddr, 0, nil, &runSize, &running) == noErr && running != 0
    }

    private static func isAnyInputRunning() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
            return false
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return false
        }

        for id in ids {
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioObjectPropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streamAddr, 0, nil, &streamSize) == noErr, streamSize > 0 else {
                continue
            }
            if isInputRunning(id) { return true }
        }
        return false
    }
}
