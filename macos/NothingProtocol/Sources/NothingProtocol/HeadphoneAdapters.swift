import Foundation

// MARK: - Build 1.1: Universal Per-Device Headphone Capabilities & Clean-Room Brand Codecs
// Strict hardware safety rule:
// - NEVER guess opcodes or write firmware.
// - Brand-specific RFCOMM controls activate ONLY when the exact verified Service Class UUID is present.
// - Clean-room implementations from publicly documented protocol notes (attributed to GalaxyBudsClient & Gadgetbridge).

public enum HeadphoneBrand: String, Codable, Equatable, Sendable {
    case nothingCMF = "NOTHING / CMF"
    case appleAirPods = "AIRPODS / BEATS"
    case samsungGalaxyBuds = "GALAXY BUDS"
    case sonyXM = "SONY XM"
    case genericBluetooth = "BLUETOOTH"
}

public struct HeadphoneCapabilities: Equatable, Sendable {
    public let brand: HeadphoneBrand
    public let deviceName: String
    public let supportsANC: Bool
    public let supportsAmbientSlider: Bool
    public let supportsEQ: Bool
    public let supportsHeadGestures: Bool
    public let supportsPerBudBattery: Bool
    public let supportsTouchLock: Bool
    public let supportsSpeakToChat: Bool
    public let supportsRingMyBuds: Bool

    public init(
        brand: HeadphoneBrand,
        deviceName: String,
        supportsANC: Bool = false,
        supportsAmbientSlider: Bool = false,
        supportsEQ: Bool = false,
        supportsHeadGestures: Bool = false,
        supportsPerBudBattery: Bool = false,
        supportsTouchLock: Bool = false,
        supportsSpeakToChat: Bool = false,
        supportsRingMyBuds: Bool = false
    ) {
        self.brand = brand
        self.deviceName = deviceName
        self.supportsANC = supportsANC
        self.supportsAmbientSlider = supportsAmbientSlider
        self.supportsEQ = supportsEQ
        self.supportsHeadGestures = supportsHeadGestures
        self.supportsPerBudBattery = supportsPerBudBattery
        self.supportsTouchLock = supportsTouchLock
        self.supportsSpeakToChat = supportsSpeakToChat
        self.supportsRingMyBuds = supportsRingMyBuds
    }

    public static func detect(deviceName: String, verifiedServiceUUIDs: Set<String> = []) -> HeadphoneCapabilities {
        let lowerUUIDs = Set(verifiedServiceUUIDs.map { $0.lowercased() })
        let lowerName = deviceName.lowercased()

        // 1. Nothing / CMF: strictly gated on Nothing RFCOMM UUID
        if lowerUUIDs.contains("aeac4a03-dff5-498f-843a-34487cf133eb") {
            return HeadphoneCapabilities(
                brand: .nothingCMF,
                deviceName: deviceName,
                supportsANC: true,
                supportsEQ: true,
                supportsPerBudBattery: true,
                supportsRingMyBuds: true
            )
        }

        // 2. Samsung Galaxy Buds: strictly gated on Samsung SPP UUID
        if lowerUUIDs.contains(GalaxyBudsCodec.sppServiceUUID.lowercased()) {
            return HeadphoneCapabilities(
                brand: .samsungGalaxyBuds,
                deviceName: deviceName,
                supportsANC: true,
                supportsEQ: true,
                supportsPerBudBattery: true,
                supportsTouchLock: true
            )
        }

        // 3. Sony WH/WF-1000XM: strictly gated on Sony MDR UUID
        if lowerUUIDs.contains(SonyMDRCodec.mdrServiceUUID.lowercased()) {
            return HeadphoneCapabilities(
                brand: .sonyXM,
                deviceName: deviceName,
                supportsANC: true,
                supportsAmbientSlider: true,
                supportsEQ: true,
                supportsPerBudBattery: true,
                supportsSpeakToChat: true
            )
        }

        // 4. Apple AirPods / Beats (public CoreAudio/IORegistry/CMHeadphoneMotionManager)
        if lowerName.contains("airpods") || lowerName.contains("beats") {
            return HeadphoneCapabilities(
                brand: .appleAirPods,
                deviceName: deviceName,
                supportsHeadGestures: lowerName.contains("pro") || lowerName.contains("max") || lowerName.contains("3") || lowerName.contains("4"),
                supportsPerBudBattery: true
            )
        }

        // 5. Universal Bluetooth fallback
        return HeadphoneCapabilities(brand: .genericBluetooth, deviceName: deviceName)
    }
}

// MARK: - AirPods Head Gesture Classifier (Nod = Approve Safe, Shake = Deny)
// Pure signal processor fed by CMHeadphoneMotionManager attitude/rotationRate samples.

public enum HeadGestureEvent: String, Equatable, Sendable {
    case nodApproveSafe
    case shakeDeny
}

public final class AirPodsHeadGestureDetector: @unchecked Sendable {
    private var pitchPeaks: [(time: TimeInterval, sign: Int)] = []
    private var yawPeaks: [(time: TimeInterval, sign: Int)] = []
    private var lastTriggerAt: TimeInterval = -10
    private let thresholdRadPerSec: Double
    private let windowSeconds: TimeInterval
    private let cooldownSeconds: TimeInterval

    public init(thresholdRadPerSec: Double = 1.6, windowSeconds: TimeInterval = 0.85, cooldownSeconds: TimeInterval = 1.5) {
        self.thresholdRadPerSec = thresholdRadPerSec
        self.windowSeconds = windowSeconds
        self.cooldownSeconds = cooldownSeconds
    }

    /// Feeds a gyroscope sample `(pitchRate, yawRate, rollRate)` in rad/s.
    /// Rejects walking/head-tilt noise by requiring dominant single-axis oscillation (two opposite peaks within 0.85s).
    public func ingest(pitchRate: Double, yawRate: Double, rollRate: Double = 0, timestamp: TimeInterval) -> HeadGestureEvent? {
        guard timestamp - lastTriggerAt >= cooldownSeconds else { return nil }
        // Reject heavy roll motion (tilting head sideways / adjusting earbuds)
        if abs(rollRate) > thresholdRadPerSec * 1.2 { return nil }

        pitchPeaks.removeAll { timestamp - $0.time > windowSeconds }
        yawPeaks.removeAll { timestamp - $0.time > windowSeconds }

        if abs(pitchRate) >= thresholdRadPerSec && abs(pitchRate) > abs(yawRate) * 1.5 {
            let sign = pitchRate > 0 ? 1 : -1
            if pitchPeaks.last?.sign != sign {
                pitchPeaks.append((timestamp, sign))
            }
            if pitchPeaks.count >= 2 {
                pitchPeaks.removeAll()
                yawPeaks.removeAll()
                lastTriggerAt = timestamp
                return .nodApproveSafe
            }
        } else if abs(yawRate) >= thresholdRadPerSec && abs(yawRate) > abs(pitchRate) * 1.5 {
            let sign = yawRate > 0 ? 1 : -1
            if yawPeaks.last?.sign != sign {
                yawPeaks.append((timestamp, sign))
            }
            if yawPeaks.count >= 2 {
                pitchPeaks.removeAll()
                yawPeaks.removeAll()
                lastTriggerAt = timestamp
                return .shakeDeny
            }
        }
        return nil
    }
}

// MARK: - Clean-Room Samsung Galaxy Buds RFCOMM Framing (Attributed to GalaxyBudsClient / Gadgetbridge specs)

public enum GalaxyBudsNoiseMode: UInt8, Equatable, Sendable {
    case off = 0x00
    case anc = 0x01
    case ambient = 0x02
}

public enum GalaxyBudsCodec {
    public static let sppServiceUUID = "2e73a4ad-332d-41fc-90e2-16bef06523f2"
    public static let som: UInt8 = 0xFD
    public static let eom: UInt8 = 0xFE

    public static let msgNoiseControl: UInt8 = 0x78
    public static let msgTouchLock: UInt8 = 0x90
    public static let msgEqualizer: UInt8 = 0x86
    public static let msgStatusUpdate: UInt8 = 0x60

    public static func crc16CCITT(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0x0000
        for b in bytes {
            crc ^= UInt16(b) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    public static func encodeFrame(msgID: UInt8, payload: [UInt8]) -> Data {
        let size = UInt16(1 + payload.count + 2) // id + payload + crc
        var body: [UInt8] = [msgID] + payload
        let crc = crc16CCITT(body)
        body.append(UInt8((crc >> 8) & 0xFF))
        body.append(UInt8(crc & 0xFF))
        var frame: [UInt8] = [som, UInt8(size & 0xFF), UInt8((size >> 8) & 0xFF)]
        frame.append(contentsOf: body)
        frame.append(eom)
        return Data(frame)
    }

    public static func decodeFrame(_ data: Data) -> (msgID: UInt8, payload: [UInt8])? {
        let bytes = [UInt8](data)
        guard bytes.count >= 7, bytes.first == som, bytes.last == eom else { return nil }
        let declaredSize = Int(bytes[1]) | (Int(bytes[2]) << 8)
        guard bytes.count == 3 + declaredSize + 1 else { return nil }
        let msgAndPayload = Array(bytes[3..<(bytes.count - 3)])
        let expectedCRC = (UInt16(bytes[bytes.count - 3]) << 8) | UInt16(bytes[bytes.count - 2])
        guard crc16CCITT(msgAndPayload) == expectedCRC, let msgID = msgAndPayload.first else { return nil }
        return (msgID, Array(msgAndPayload.dropFirst()))
    }

    public static func setNoiseMode(_ mode: GalaxyBudsNoiseMode) -> Data {
        encodeFrame(msgID: msgNoiseControl, payload: [mode.rawValue])
    }

    public static func setTouchLock(_ locked: Bool) -> Data {
        encodeFrame(msgID: msgTouchLock, payload: [locked ? 0x01 : 0x00])
    }
}

// MARK: - Clean-Room Sony WH/WF-1000XM MDR Framing (Attributed to Gadgetbridge / Sony MDR protocol notes)

public enum SonyMDRCodec {
    public static let mdrServiceUUID = "96cc203e-5068-46ad-b32d-e316f5e069ba"
    public static let startMarker: UInt8 = 0x3E
    public static let endMarker: UInt8 = 0x3C
    public static let dataTypeMDR: UInt8 = 0x0C

    public static func checksum(_ bytes: [UInt8]) -> UInt8 {
        var sum: UInt32 = 0
        for b in bytes { sum &+= UInt32(b) }
        return UInt8(sum & 0xFF)
    }

    public static func encodeFrame(seq: UInt8 = 0, payload: [UInt8]) -> Data {
        let len = UInt32(payload.count)
        var inner: [UInt8] = [
            dataTypeMDR,
            seq,
            UInt8((len >> 24) & 0xFF),
            UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF),
            UInt8(len & 0xFF),
        ]
        inner.append(contentsOf: payload)
        let cs = checksum(inner)
        var out: [UInt8] = [startMarker]
        out.append(contentsOf: inner)
        out.append(cs)
        out.append(endMarker)
        return Data(out)
    }

    public static func decodeFrame(_ data: Data) -> (seq: UInt8, payload: [UInt8])? {
        let bytes = [UInt8](data)
        guard bytes.count >= 9, bytes.first == startMarker, bytes.last == endMarker else { return nil }
        let inner = Array(bytes[1..<(bytes.count - 2)])
        let expectedCS = bytes[bytes.count - 2]
        guard checksum(inner) == expectedCS, inner.count >= 6 else { return nil }
        let seq = inner[1]
        let payload = Array(inner.dropFirst(6))
        return (seq, payload)
    }

    /// Sets Sony ANC / Ambient Sound level (`0` = full ANC, `1...20` = Ambient sound level).
    public static func setAmbientLevel(_ level: Int, seq: UInt8 = 0) -> Data {
        let clamped = UInt8(max(0, min(20, level)))
        let isAmbient: UInt8 = clamped == 0 ? 0x00 : 0x01
        return encodeFrame(seq: seq, payload: [0x68, 0x02, isAmbient, clamped])
    }

    /// Toggles Sony Speak-to-Chat (`true` = pause audio when you speak).
    public static func setSpeakToChat(_ enabled: Bool, seq: UInt8 = 0) -> Data {
        encodeFrame(seq: seq, payload: [0x98, 0x01, enabled ? 0x01 : 0x00])
    }
}
