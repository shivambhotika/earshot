import Foundation

// MARK: - Dual Connection Models & Cited Codecs
// Source citation: yashraut362/nothing-x-mac — web/core/commands.js
//   - decodeDualList (lines 273-289)
//   - encodeDualListRequest (line 291)
//   - decodeDualDeviceEvent (lines 294-297)
//   - encodeDualConnect (line 298)

public struct DualDeviceEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { mac }
    public let mac: String
    public let name: String
    public let isSelf: Bool
    public var isConnected: Bool

    public init(mac: String, name: String, isSelf: Bool, isConnected: Bool) {
        self.mac = mac
        self.name = name
        self.isSelf = isSelf
        self.isConnected = isConnected
    }
}

public struct DualDeviceEvent: Equatable, Sendable {
    public let mac: String
    public let isConnected: Bool

    public init(mac: String, isConnected: Bool) {
        self.mac = mac
        self.isConnected = isConnected
    }
}

// MARK: - Gesture Models & Cited Codecs
// Source citation: yashraut362/nothing-x-mac — web/core/commands.js
//   - decodeGestures (lines 309-318)
//   - encodeGesture (line 321)
// Source citation: yashraut362/nothing-x-mac — web/core/gesture-profiles.js
//   - PROFILES.cmfTap (lines 25-48): left=2, right=3; doubleTap=2, tripleTap=3, tapHold=7, doubleTapHold=9

public struct GestureRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(device)-\(button)-\(type)" }
    public let device: UInt8   // 2 = left bud, 3 = right bud
    public let button: UInt8   // 1 = default touch/pinch surface
    public let type: UInt8     // 2 = double tap, 3 = triple tap, 7 = tap & hold, 9 = double tap & hold
    public let action: UInt8   // 1=Off, 2=Play/Pause, 8=Skip Back, 9=Skip Forward, 11=Voice, 18=Vol+, 19=Vol-, 10/20/21/22=Noise

    public init(device: UInt8, button: UInt8 = 0x01, type: UInt8, action: UInt8) {
        self.device = device
        self.button = button
        self.type = type
        self.action = action
    }

    public var sideLabel: String {
        switch device {
        case 2: return "LEFT"
        case 3: return "RIGHT"
        default: return "DEV \(device)"
        }
    }

    public var typeLabel: String {
        switch type {
        case 2: return "Double Tap"
        case 3: return "Triple Tap"
        case 7: return "Tap & Hold"
        case 9: return "Double Tap & Hold"
        default: return "Gesture \(type)"
        }
    }

    public var actionLabel: String {
        switch action {
        case 1: return "Off"
        case 2: return "Play/Pause"
        case 8: return "Skip Back"
        case 9: return "Skip Forward"
        case 11: return "Voice Assistant"
        case 18: return "Volume Up"
        case 19: return "Volume Down"
        case 10, 20, 21, 22: return "Noise Control"
        default: return "Action \(action)"
        }
    }
}

public extension NothingCodec {
    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:decodeDualList` (lines 273-289).
    /// Payload: `[?, ?, count, (flags, mac×6, nameLength, name…) × count]`
    static func decodeDualList(_ payload: [UInt8]) -> [DualDeviceEntry] {
        guard payload.count >= 3 else { return [] }
        let count = Int(payload[2])
        var devices: [DualDeviceEntry] = []
        var at = 3
        for _ in 0..<count {
            guard at + 8 <= payload.count else { break }
            let flags = payload[at]
            let macBytes = Array(payload[(at + 1)..<(at + 7)])
            let mac = macBytes.map { String(format: "%02X", $0) }.joined(separator: "-")
            let nameLen = Int(payload[at + 7] & 0x7F)
            let nameEnd = min(payload.count, at + 8 + nameLen)
            let nameData = Data(payload[(at + 8)..<nameEnd])
            let name = String(data: nameData, encoding: .utf8) ?? mac
            devices.append(DualDeviceEntry(
                mac: mac,
                name: name,
                isSelf: (flags & 0xF0) != 0,
                isConnected: (flags & 0x0F) != 0
            ))
            at += 8 + nameLen
        }
        return devices
    }

    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:encodeDualListRequest` (line 291).
    static func encodeDualListRequest(start: UInt8 = 0) -> [UInt8] {
        [start]
    }

    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:decodeDualDeviceEvent` (lines 294-297).
    static func decodeDualDeviceEvent(_ payload: [UInt8]) -> DualDeviceEvent? {
        guard payload.count >= 7 else { return nil }
        let mac = payload[1..<7].map { String(format: "%02X", $0) }.joined(separator: "-")
        return DualDeviceEvent(mac: mac, isConnected: payload[0] == 1)
    }

    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:encodeDualConnect` (line 298).
    static func encodeDualConnect(mac: String, connect: Bool) -> [UInt8]? {
        let parts = mac.split { $0 == "-" || $0 == ":" }
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = [connect ? 0x01 : 0x00]
        for p in parts {
            guard let b = UInt8(p, radix: 16) else { return nil }
            bytes.append(b)
        }
        return bytes
    }

    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:decodeGestures` (lines 309-318).
    /// Payload: `[count, (device, button, gestureType, action) × count]`
    static func decodeGestures(_ payload: [UInt8]) -> [GestureRecord] {
        guard let first = payload.first else { return [] }
        let count = Int(first)
        var records: [GestureRecord] = []
        for i in 0..<count {
            let at = 1 + i * 4
            guard at + 3 < payload.count else { break }
            records.append(GestureRecord(
                device: payload[at],
                button: payload[at + 1],
                type: payload[at + 2],
                action: payload[at + 3]
            ))
        }
        return records
    }

    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:encodeGesture` (line 321).
    /// Payload: `[1, device, button, gestureType, action]`
    static func encodeGesture(device: UInt8, type: UInt8, action: UInt8, button: UInt8 = 0x01) -> [UInt8] {
        [0x01, device, button, type, action]
    }
}

// MARK: - Custom EQ Share Codec, Throttle & Local Preset Store (Phase 2.1)

public struct SavedEQPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var bass: Int
    public var mid: Int
    public var treble: Int
    public let isBuiltIn: Bool

    public init(id: String = UUID().uuidString, name: String, bass: Int, mid: Int, treble: Int, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.bass = max(-6, min(6, bass))
        self.mid = max(-6, min(6, mid))
        self.treble = max(-6, min(6, treble))
        self.isBuiltIn = isBuiltIn
    }

    public var bands: CustomEQBands {
        CustomEQBands(bass: bass, mid: mid, treble: treble)
    }
}

/// Strict parser/encoder for `np-eq:1:<bass>,<mid>,<treble>:<name>`.
public enum EQShareCodec {
    public static func encode(bass: Int, mid: Int, treble: Int, name: String) -> String {
        let b = max(-6, min(6, bass))
        let m = max(-6, min(6, mid))
        let t = max(-6, min(6, treble))
        let clean = sanitizeName(name)
        return "np-eq:1:\(b),\(m),\(t):\(clean)"
    }

    public static func decode(_ raw: String) -> SavedEQPreset? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("np-eq:1:") else { return nil }
        let rest = String(trimmed.dropFirst("np-eq:1:".count))
        let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let nums = parts[0].split(separator: ",", omittingEmptySubsequences: false)
        guard nums.count == 3,
              let b = Int(nums[0]),
              let m = Int(nums[1]),
              let t = Int(nums[2]) else {
            return nil
        }
        let cleanName = sanitizeName(String(parts[1]))
        guard !cleanName.isEmpty else { return nil }
        return SavedEQPreset(name: cleanName, bass: b, mid: m, treble: t, isBuiltIn: false)
    }

    public static func sanitizeName(_ raw: String) -> String {
        let printable = raw.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && !CharacterSet.controlCharacters.contains(scalar)
        }
        let str = String(String.UnicodeScalarView(printable)).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(str.prefix(24))
    }
}

/// Pure drag-write throttler: at most 1 write per `minInterval` (300ms), coalescing newer values.
public struct EQWriteThrottler: Sendable {
    public let minInterval: TimeInterval
    public private(set) var lastSentAt: Date?
    public private(set) var pending: CustomEQBands?

    public init(minInterval: TimeInterval = 0.3) {
        self.minInterval = minInterval
    }

    /// Returns bands to send immediately, or `nil` if throttled (stored as single coalesced pending value).
    public mutating func submit(_ bands: CustomEQBands, at now: Date, force: Bool = false) -> CustomEQBands? {
        if force {
            pending = nil
            lastSentAt = now
            return bands
        }
        if let last = lastSentAt, now.timeIntervalSince(last) < minInterval {
            pending = bands
            return nil
        }
        pending = nil
        lastSentAt = now
        return bands
    }

    public mutating func flushPending(at now: Date) -> CustomEQBands? {
        guard let p = pending else { return nil }
        pending = nil
        lastSentAt = now
        return p
    }
}

/// Persists up to 20 user EQ presets in `eq-presets.json` (mode `0600`) alongside 3 built-ins.
public final class EQPresetStore: @unchecked Sendable {
    public static let builtIns: [SavedEQPreset] = [
        SavedEQPreset(id: "builtin-voice", name: "VOICE", bass: -2, mid: 3, treble: 2, isBuiltIn: true),
        SavedEQPreset(id: "builtin-focus", name: "FOCUS", bass: 2, mid: -1, treble: 0, isBuiltIn: true),
        SavedEQPreset(id: "builtin-flat", name: "FLAT", bass: 0, mid: 0, treble: 0, isBuiltIn: true),
    ]

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("NothingPilot", isDirectory: true)
            self.fileURL = base.appendingPathComponent("eq-presets.json")
        }
    }

    public func loadAll() -> [SavedEQPreset] {
        Self.builtIns + loadUserPresets()
    }

    public func loadUserPresets() -> [SavedEQPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([SavedEQPreset].self, from: data) else {
            return []
        }
        return list.filter { !$0.isBuiltIn }
    }

    @discardableResult
    public func saveUserPreset(_ preset: SavedEQPreset) -> [SavedEQPreset] {
        var list = loadUserPresets()
        if let idx = list.firstIndex(where: { $0.id == preset.id }) {
            list[idx] = preset
        } else {
            guard list.count < 20 else { return Self.builtIns + list }
            list.append(preset)
        }
        persist(list)
        return Self.builtIns + list
    }

    @discardableResult
    public func deleteUserPreset(id: String) -> [SavedEQPreset] {
        let list = loadUserPresets().filter { $0.id != id }
        persist(list)
        return Self.builtIns + list
    }

    private func persist(_ list: [SavedEQPreset]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }
}

/// Phase 2.4: Local snapshot of verified, non-destructive bud settings (`SAVE MY BUDS SETUP`).
public struct BudsSetupSnapshot: Codable, Equatable, Sendable {
    public let noiseMode: String?
    public let ancStrength: String?
    public let eqPresetID: UInt8?
    public let customBass: Float?
    public let customMid: Float?
    public let customTreble: Float?
    public let bassEnabled: Bool?
    public let bassLevel: Int?
    public let lowLatencyEnabled: Bool?
    public let inEarDetectionEnabled: Bool?

    public init(
        noiseMode: String? = nil,
        ancStrength: String? = nil,
        eqPresetID: UInt8? = nil,
        customBass: Float? = nil,
        customMid: Float? = nil,
        customTreble: Float? = nil,
        bassEnabled: Bool? = nil,
        bassLevel: Int? = nil,
        lowLatencyEnabled: Bool? = nil,
        inEarDetectionEnabled: Bool? = nil
    ) {
        self.noiseMode = noiseMode
        self.ancStrength = ancStrength
        self.eqPresetID = eqPresetID
        self.customBass = customBass
        self.customMid = customMid
        self.customTreble = customTreble
        self.bassEnabled = bassEnabled
        self.bassLevel = bassLevel
        self.lowLatencyEnabled = lowLatencyEnabled
        self.inEarDetectionEnabled = inEarDetectionEnabled
    }
}
