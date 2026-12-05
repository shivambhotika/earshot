import Foundation

/// Verified Nothing & CMF command opcodes.
/// Referenced from `ear-web` and `nothing-x-mac`.
public enum NothingCommand: UInt16, Sendable {
    case getBattery = 0xC007
    case getNoiseMode = 0xC01E
    case setNoiseMode = 0xF00F
    case getBass = 0xC04E
    case setBass = 0xF051
    case getInEar = 0xC00E
    case setInEar = 0xF004
    case getLowLatency = 0xC041
    case setLowLatency = 0xF040
    case getFirmware = 0xC042
    case ring = 0xF002

    // Equalizer presets: Nothing uses EQ, CMF uses Listening Mode.
    case getEQ = 0xC01F
    case setEQ = 0xF010
    case getListeningMode = 0xC050
    case setListeningMode = 0xF01D
    case getCustomEQ = 0xC044
    case setCustomEQ = 0xF041

    // Spatial Audio
    case getSpatialAudio = 0xC04F
    case setSpatialAudio = 0xF052

    // Dual Connection
    case getDualEnable = 0xC027
    case setDualEnable = 0xF01A
    case getDualList = 0xC028
    case setDualConnect = 0xF01B

    // Gestures
    case getGestures = 0xC018
    case setGesture = 0xF003
}

/// Incoming response & unsolicited notification command IDs.
public enum NothingResponse {
    public static let battery: Set<UInt16> = [0x4007, 0xE001, 0x6001]
    public static let noiseMode: Set<UInt16> = [0x401E, 0xE003, 0x6003]
    public static let bass: Set<UInt16> = [0x404E]
    public static let inEar: Set<UInt16> = [0x400E]
    public static let lowLatency: Set<UInt16> = [0x4041]
    public static let firmware: Set<UInt16> = [0x4042]
    public static let eqPreset: Set<UInt16> = [0x401F, 0x4050]
    public static let customEQ: Set<UInt16> = [0x4044]
    public static let spatialAudio: Set<UInt16> = [0x404F]
    public static let dualEnable: Set<UInt16> = [0x4027]
    public static let dualList: Set<UInt16> = [0x4028]
    public static let dualDeviceEvent: Set<UInt16> = [0xE00E]
    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js` (Response.GESTURES = 0x4018).
    public static let gestures: Set<UInt16> = [0x4018]
    /// Intentionally EMPTY until verified via listen-only hardware capture (see docs/WEAR_STATUS_CAPTURE.md).
    public static let wearStatus: Set<UInt16> = []
}

public struct WearStatus: Equatable, Sendable {
    public var left: Bool?
    public var right: Bool?

    public init(left: Bool? = nil, right: Bool? = nil) {
        self.left = left
        self.right = right
    }
}

// MARK: - Domain Types

public struct BatteryPart: Equatable, Sendable {
    public let level: Int
    public let isCharging: Bool

    public init(level: Int, isCharging: Bool) {
        self.level = level
        self.isCharging = isCharging
    }
}

public struct BatteryStatus: Equatable, Sendable {
    public var left: BatteryPart?
    public var right: BatteryPart?
    public var caseUnit: BatteryPart?
    public var stereo: BatteryPart?

    public init(
        left: BatteryPart? = nil,
        right: BatteryPart? = nil,
        caseUnit: BatteryPart? = nil,
        stereo: BatteryPart? = nil
    ) {
        self.left = left
        self.right = right
        self.caseUnit = caseUnit
        self.stereo = stereo
    }

    /// Lowest active bud/headphone battery level for compact Notch display.
    public var lowestPrimaryLevel: Int? {
        if let stereo { return stereo.level }
        let buds = [left?.level, right?.level].compactMap { $0 }
        return buds.min()
    }
}

public enum NoiseControlMode: String, Equatable, Sendable, CaseIterable {
    case anc
    case transparency
    case off
}

public enum ANCStrength: String, Equatable, Sendable, CaseIterable {
    case low
    case mid
    case high
    case adaptive
}

public struct NoiseControlState: Equatable, Sendable {
    public let mode: NoiseControlMode
    public let strength: ANCStrength?

    public init(mode: NoiseControlMode, strength: ANCStrength? = nil) {
        self.mode = mode
        self.strength = mode == .anc ? (strength ?? .high) : nil
    }
}

public struct BassEnhanceState: Equatable, Sendable {
    public let isEnabled: Bool
    public let level: Int?
    public let wireValue: UInt8

    public init(isEnabled: Bool, level: Int?, wireValue: UInt8) {
        self.isEnabled = isEnabled
        self.level = level
        self.wireValue = wireValue
    }
}

public struct CustomEQBands: Equatable, Sendable {
    public var bass: Int
    public var mid: Int
    public var treble: Int

    public init(bass: Int = 0, mid: Int = 0, treble: Int = 0) {
        self.bass = min(max(bass, -6), 6)
        self.mid = min(max(mid, -6), 6)
        self.treble = min(max(treble, -6), 6)
    }
}

public enum RingSide: String, Equatable, Sendable {
    case left
    case right
    case both
}

public enum SpatialAudioMode: String, Equatable, Sendable, CaseIterable {
    case off
    case headTracked
    case fixed
    case concert
    case theatre
    case game
}

public struct DualConnectedDevice: Equatable, Sendable {
    public let macAddress: String
    public let name: String
    public let isSelf: Bool
    public let isConnected: Bool

    public init(macAddress: String, name: String, isSelf: Bool, isConnected: Bool) {
        self.macAddress = macAddress
        self.name = name
        self.isSelf = isSelf
        self.isConnected = isConnected
    }
}

// MARK: - Payload Codecs

public enum NothingCodec {
    // ---- Battery ----
    public static func decodeBattery(_ payload: [UInt8]) -> BatteryStatus {
        var status = BatteryStatus()
        guard let count = payload.first else { return status }
        for i in 0..<Int(count) {
            let idx = 1 + i * 2
            guard idx + 1 < payload.count else { break }
            let partID = payload[idx]
            let raw = payload[idx + 1]
            let part = BatteryPart(level: Int(raw & 0x7F), isCharging: (raw & 0x80) != 0)
            switch partID {
            case 0x02: status.left = part
            case 0x03: status.right = part
            case 0x04: status.caseUnit = part
            case 0x06: status.stereo = part
            default: break
            }
        }
        return status
    }

    // ---- Noise Control ----
    public static func decodeNoiseMode(_ payload: [UInt8]) -> NoiseControlState? {
        guard payload.count >= 2 else { return nil }
        switch payload[1] {
        case 0x01: return NoiseControlState(mode: .anc, strength: .high)
        case 0x02: return NoiseControlState(mode: .anc, strength: .mid)
        case 0x03: return NoiseControlState(mode: .anc, strength: .low)
        case 0x04: return NoiseControlState(mode: .anc, strength: .adaptive)
        case 0x05: return NoiseControlState(mode: .off)
        case 0x07: return NoiseControlState(mode: .transparency)
        default: return nil
        }
    }

    public static func encodeNoiseMode(_ mode: NoiseControlMode, strength: ANCStrength = .high) -> [UInt8] {
        let code: UInt8
        switch mode {
        case .anc:
            switch strength {
            case .high: code = 0x01
            case .mid: code = 0x02
            case .low: code = 0x03
            case .adaptive: code = 0x04
            }
        case .off:
            code = 0x05
        case .transparency:
            code = 0x07
        }
        return [0x01, code, 0x00]
    }

    // ---- Bass Enhance / Ultra Bass ----
    private static let threeStepWire: [UInt8] = [0, 5, 10]

    public static func decodeBass(_ payload: [UInt8], steps: Int) -> BassEnhanceState {
        let enabled = (payload.first ?? 0) == 1
        let wire = payload.count > 1 ? payload[1] : 0
        let level: Int?
        if steps == 3 {
            if let idx = threeStepWire.firstIndex(of: wire), idx > 0 {
                level = idx
            } else {
                level = nil
            }
        } else {
            level = (wire >= 2 && wire <= 10 && wire % 2 == 0) ? Int(wire / 2) : nil
        }
        return BassEnhanceState(isEnabled: enabled, level: level, wireValue: wire)
    }

    public static func encodeBass(enabled: Bool, level: Int, steps: Int) -> [UInt8] {
        let clamped = steps == 3 ? min(max(level, 1), 2) : min(max(level, 1), 5)
        let wire: UInt8
        if steps == 3 {
            wire = enabled ? threeStepWire[clamped] : 0
        } else {
            wire = UInt8(clamped * 2)
        }
        return [enabled ? 0x01 : 0x00, wire]
    }

    // ---- In-Ear Detection ----
    public static func decodeInEar(_ payload: [UInt8]) -> Bool {
        payload.count >= 3 && payload[2] == 1
    }

    public static func encodeInEar(_ enabled: Bool) -> [UInt8] {
        [0x01, 0x01, enabled ? 0x01 : 0x00]
    }

    // ---- Low Latency ----
    public static func decodeLowLatency(_ payload: [UInt8]) -> Bool {
        payload.first == 1
    }

    public static func encodeLowLatency(_ enabled: Bool) -> [UInt8] {
        [enabled ? 0x01 : 0x02, 0x00]
    }

    // ---- Firmware ----
    public static func decodeFirmware(_ payload: [UInt8]) -> String {
        let trimmed = payload.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // ---- Find My Buds / Ring ----
    public static func encodeRing(style: RingStyle, side: RingSide, on: Bool) -> [UInt8] {
        let flag: UInt8 = on ? 0x01 : 0x00
        switch style {
        case .single:
            return [flag]
        case .headphone:
            return [0x06, flag]
        case .buds:
            let part: UInt8 = (side == .left) ? 0x02 : 0x03
            return [part, flag]
        }
    }

    // ---- EQ Presets ----
    public static func decodePreset(_ payload: [UInt8]) -> UInt8? {
        payload.first
    }

    public static func encodePreset(_ id: UInt8) -> [UInt8] {
        [id, 0x00]
    }

    // ---- Custom 3-Band EQ ----
    public static func decodeCustomEQ(_ payload: [UInt8]) -> CustomEQBands {
        guard let count = payload.first else { return CustomEQBands() }
        var bass = 0
        var mid = 0
        var treble = 0
        let bandBytes = 13
        for i in 0..<Int(count) {
            let at = 5 + i * bandBytes
            guard at + 5 <= payload.count else { break }
            let filterType = payload[at]
            let gain = Int(readFloat32LE(payload, offset: at + 1).rounded())
            switch filterType {
            case 0: bass = gain
            case 1: mid = gain
            case 2: treble = gain
            default: break
            }
        }
        return CustomEQBands(bass: bass, mid: mid, treble: treble)
    }

    public static func encodeCustomEQ(_ bands: CustomEQBands, trebleHz: Float) -> [UInt8] {
        let filters: [(type: UInt8, gain: Float, freq: Float, q: Float)] = [
            (1, Float(bands.mid), 980, 0.7),
            (2, Float(bands.treble), trebleHz, 1.0),
            (0, Float(bands.bass), 140, 0.8)
        ]
        var bytes: [UInt8] = [UInt8(filters.count)]
        let maxGain = max(0, Float(max(bands.bass, max(bands.mid, bands.treble))))
        let totalGain: Float = maxGain > 0 ? -maxGain : 0
        appendFloat32LE(totalGain, to: &bytes)
        for f in filters {
            bytes.append(f.type)
            appendFloat32LE(f.gain, to: &bytes)
            appendFloat32LE(f.freq, to: &bytes)
            appendFloat32LE(f.q, to: &bytes)
        }
        bytes.append(contentsOf: repeatElement(UInt8(0), count: filters.count * 3))
        return bytes
    }

    // ---- Spatial Audio ----
    public static func decodeSpatialAudio(_ payload: [UInt8]) -> SpatialAudioMode {
        let mode = payload.first ?? 0
        let head = payload.count > 1 ? payload[1] : 0
        if head == 1 { return .headTracked }
        switch mode {
        case 1: return .fixed
        case 2: return .concert
        case 3: return .theatre
        case 4: return .game
        default: return .off
        }
    }

    public static func encodeSpatialAudio(_ mode: SpatialAudioMode) -> [UInt8] {
        switch mode {
        case .off: return [0, 0]
        case .headTracked: return [1, 1]
        case .fixed: return [1, 0]
        case .concert: return [2, 0]
        case .theatre: return [3, 0]
        case .game: return [4, 0]
        }
    }

    // ---- Dual Connection ----
    public static func decodeDualEnable(_ payload: [UInt8]) -> Bool {
        payload.first == 1
    }

    public static func encodeDualEnable(_ enabled: Bool) -> [UInt8] {
        [enabled ? 0x01 : 0x00]
    }

    /// Decodes a verified 2-byte `[leftWorn, rightWorn]` wear-status payload (0x00 = out, 0x01 = in ear).
    /// Only invoked when `DeviceCapabilities.wearStatusVerified == true` AND `NothingResponse.wearStatus.contains(cmd)`.
    public static func decodeWearStatus(_ payload: [UInt8]) -> WearStatus? {
        guard payload.count >= 2 else { return nil }
        let l = payload[0]
        let r = payload[1]
        guard (l == 0 || l == 1) && (r == 0 || r == 1) else { return nil }
        return WearStatus(left: l == 1, right: r == 1)
    }

    private static func readFloat32LE(_ bytes: [UInt8], offset: Int) -> Float {
        let bits = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        return Float(bitPattern: bits)
    }

    private static func appendFloat32LE(_ value: Float, to buffer: inout [UInt8]) {
        let bits = value.bitPattern
        buffer.append(UInt8(bits & 0xFF))
        buffer.append(UInt8((bits >> 8) & 0xFF))
        buffer.append(UInt8((bits >> 16) & 0xFF))
        buffer.append(UInt8((bits >> 24) & 0xFF))
    }
}
