import Foundation
import AppKit
import CoreAudio
import Darwin

// MARK: - 1-Click Jump to Agent Terminal / IDE Window

public enum SessionWindowFocuser {
    private static let knownBundleIDsByApp: [String: [String]] = [
        "cursor": ["com.todesktop.230313mzl4w4u92"],
        "vs code": ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
        "vscode": ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
        "windsurf": ["com.exafunction.windsurf"],
        "zed": ["dev.zed.Zed"],
        "ghostty": ["com.mitchellh.ghostty"],
        "iterm2": ["com.googlecode.iterm2"],
        "iterm.app": ["com.googlecode.iterm2"],
        "warp": ["dev.warp.Warp-Stable", "dev.warp.Warp"],
        "kitty": ["net.kovidgoyal.kitty"],
        "wezterm": ["com.github.wez.wezterm"],
        "alacritty": ["org.alacritty"],
        "terminal": ["com.apple.Terminal"],
    ]

    public static func cleanRepoPath(_ raw: String) -> String {
        if let pipeIdx = raw.firstIndex(of: "|") {
            let after = raw[raw.index(after: pipeIdx)...]
            if after.hasPrefix("/") || after.hasPrefix("~") {
                return String(after)
            }
        }
        return raw
    }

    @MainActor
    @discardableResult
    public static func focusSession(
        bundleID: String?,
        appName: String?,
        pid: Int? = nil,
        repoPath: String? = nil
    ) -> Bool {
        // 1. Exact bundle identifier match
        if let bundleID, !bundleID.isEmpty {
            let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if let app = matches.first {
                return app.activate(options: [.activateAllWindows])
            }
        }

        // 2. Known app name -> bundle identifier table
        if let appName, !appName.isEmpty {
            let key = appName.lowercased()
            if let candidates = knownBundleIDsByApp[key] {
                for bid in candidates {
                    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                        return app.activate(options: [.activateAllWindows])
                    }
                }
            }
            if let byLocalizedName = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName?.caseInsensitiveCompare(appName) == .orderedSame
            }) {
                return byLocalizedName.activate(options: [.activateAllWindows])
            }
        }

        // 3. Fallback: try running terminal / IDE apps in developer preference order
        let fallbacks = [
            "com.todesktop.230313mzl4w4u92",
            "com.mitchellh.ghostty",
            "com.googlecode.iterm2",
            "dev.warp.Warp-Stable",
            "com.apple.Terminal",
            "com.microsoft.VSCode",
        ]
        for bid in fallbacks {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                return app.activate(options: [.activateAllWindows])
            }
        }

        // 4. Last resort: open repo in Finder
        if let repoPath, !repoPath.isEmpty {
            let cleaned = cleanRepoPath(repoPath)
            if FileManager.default.fileExists(atPath: cleaned) {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cleaned)
                return true
            }
        }
        return false
    }
}

// MARK: - Part 5: Universal Bluetooth Headphones Monitor (AirPods, Sony, Bose, Beats, etc.)

public struct StandardBluetoothHeadphoneInfo: Equatable, Sendable {
    public let name: String
    public let batteryPercent: Int?
    public let leftBatteryPercent: Int?
    public let rightBatteryPercent: Int?
    public let caseBatteryPercent: Int?
}

public enum StandardBluetoothAudioMonitor {
    public static func currentConnectedHeadphones() -> StandardBluetoothHeadphoneInfo? {
        guard let outID = defaultOutputDeviceID(), isBluetoothDevice(outID) else {
            return nil
        }
        let name = deviceName(outID)
        guard !name.isEmpty else { return nil }
        let bats = readIORegistryBluetoothBatteries(matchingName: name)
        return StandardBluetoothHeadphoneInfo(
            name: name,
            batteryPercent: bats.single,
            leftBatteryPercent: bats.left,
            rightBatteryPercent: bats.right,
            caseBatteryPercent: bats.caseUnit
        )
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : nil
    }

    private static func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func deviceName(_ deviceID: AudioDeviceID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name)
        guard status == noErr, let cf = name?.takeRetainedValue() else { return "" }
        return cf as String
    }

    private static func readIORegistryBluetoothBatteries(matchingName: String) -> (single: Int?, left: Int?, right: Int?, caseUnit: Int?) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-r", "-c", "AppleDeviceManagementHIDEventService", "-l", "-d", "1"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return (nil, nil, nil, nil) }
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            var single: Int?
            var left: Int?
            var right: Int?
            var caseUnit: Int?
            for line in out.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.contains("\"BatteryPercent\" ="), let v = extractIntAfterEquals(t) { single = v }
                if t.contains("\"BatteryPercentLeft\" ="), let v = extractIntAfterEquals(t) { left = v }
                if t.contains("\"BatteryPercentRight\" ="), let v = extractIntAfterEquals(t) { right = v }
                if t.contains("\"BatteryPercentCase\" ="), let v = extractIntAfterEquals(t) { caseUnit = v }
            }
            return (single, left, right, caseUnit)
        } catch {
            return (nil, nil, nil, nil)
        }
    }

    private static func extractIntAfterEquals(_ line: String) -> Int? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let rhs = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if let val = Int(rhs), (0...100).contains(val) { return val }
        return nil
    }
}

// MARK: - Part 4: Zero-AppleScript macOS MediaRemote Now Playing Reader (Graceful Fallback)

public struct MediaRemoteSnapshot: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let isPlaying: Bool
}

public enum NowPlayingMediaRemoteBridge {
    private typealias MRGetNowPlayingInfoFn = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void

    public static func queryNowPlaying(timeout: TimeInterval = 0.25) -> MediaRemoteSnapshot? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) else {
            return nil
        }
        defer { dlclose(handle) }
        guard let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") else {
            return nil
        }
        let fn = unsafeBitCast(sym, to: MRGetNowPlayingInfoFn.self)
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var snap: MediaRemoteSnapshot? }
        let box = Box()
        let cbQueue = DispatchQueue(label: "com.nothingpilot.mediaremote.cb")
        fn(cbQueue) { info in
            let title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double)
                ?? Double((info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Int) ?? 0)
            if !title.isEmpty {
                box.snap = MediaRemoteSnapshot(title: title, artist: artist, isPlaying: rate > 0.01)
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeout)
        return box.snap
    }
}
