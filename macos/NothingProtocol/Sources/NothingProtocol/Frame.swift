import Foundation

/// Low-level Nothing / CMF RFCOMM binary packet framing.
///
/// Protocol framing referenced from open-source community projects:
/// `ear-web` (github.com/radiance-project/ear-web) and `nothing-x-mac` (github.com/yashraut362/nothing-x-mac).
///
/// Frame layout:
/// - `[0]`      `0x55` start byte
/// - `[1..2]`   flags (`0x60 0x01` when sending)
/// - `[3..4]`   command ID, little-endian `UInt16`
/// - `[5]`      payload length (`UInt8`)
/// - `[6]`      reserved (`0x00`)
/// - `[7]`      operation ID (`UInt8`)
/// - `[8..]`    payload bytes
/// - `[..+2]`   CRC-16/Modbus, little-endian `UInt16`
public struct NothingFrame: Equatable, Sendable {
    public static let startByte: UInt8 = 0x55
    public static let headerLength: Int = 8
    public static let crcLength: Int = 2

    public let command: UInt16
    public let operationID: UInt8
    public let payload: [UInt8]

    public init(command: UInt16, operationID: UInt8 = 0, payload: [UInt8] = []) {
        self.command = command
        self.operationID = operationID
        self.payload = payload
    }

    /// Computes CRC-16/Modbus (init `0xFFFF`, polynomial `0xA001`).
    public static func crc16Modbus(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    /// Encodes this frame into wire bytes including the trailing CRC-16/Modbus.
    public func encode() -> [UInt8] {
        var body: [UInt8] = [
            Self.startByte,
            0x60,
            0x01,
            UInt8(command & 0xFF),
            UInt8((command >> 8) & 0xFF),
            UInt8(truncatingIfNeeded: payload.count),
            0x00,
            operationID
        ]
        body.append(contentsOf: payload)

        let crc = Self.crc16Modbus(body)
        body.append(UInt8(crc & 0xFF))
        body.append(UInt8((crc >> 8) & 0xFF))
        return body
    }
}

/// Stateful streaming parser that handles fragmented or coalesced RFCOMM chunks.
public final class FrameParser {
    private var buffer: [UInt8] = []

    public init() {}

    /// Appends an incoming byte chunk and returns any complete frames extracted.
    public func push(_ chunk: [UInt8]) -> [NothingFrame] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(contentsOf: chunk)
        var frames: [NothingFrame] = []

        while true {
            guard let start = buffer.firstIndex(of: NothingFrame.startByte) else {
                buffer.removeAll(keepingCapacity: true)
                break
            }
            if start > 0 {
                buffer.removeFirst(start)
            }
            guard buffer.count >= NothingFrame.headerLength else {
                break
            }

            let payloadLen = Int(buffer[5])
            let bodyLength = NothingFrame.headerLength + payloadLen
            guard buffer.count >= bodyLength else {
                break
            }

            let body = Array(buffer[0..<bodyLength])
            var frameLength = bodyLength

            if buffer.count >= bodyLength + NothingFrame.crcLength {
                let receivedCRC = UInt16(buffer[bodyLength]) | (UInt16(buffer[bodyLength + 1]) << 8)
                if receivedCRC == NothingFrame.crc16Modbus(body) {
                    frameLength += NothingFrame.crcLength
                }
            }

            let command = UInt16(body[3]) | (UInt16(body[4]) << 8)
            let opID = body[7]
            let payload = Array(body[NothingFrame.headerLength..<bodyLength])

            frames.append(NothingFrame(command: command, operationID: opID, payload: payload))
            buffer.removeFirst(frameLength)
        }

        return frames
    }

    public func reset() {
        buffer.removeAll(keepingCapacity: false)
    }
}
