import Foundation

public struct CapturedFrameRecord: Codable, Equatable, Sendable {
    public let ts: Double
    public let kind: String // "frame" | "marker"
    public let cmdHex: String?
    public let payloadHex: String?
    public let marker: String?

    public init(ts: Double, kind: String, cmdHex: String? = nil, payloadHex: String? = nil, marker: String? = nil) {
        self.ts = ts
        self.kind = kind
        self.cmdHex = cmdHex
        self.payloadHex = payloadHex
        self.marker = marker
    }
}

public struct WearCandidate: Equatable, Sendable {
    public let cmdHex: String
    public let matchedMarkers: Int
    public let totalMarkers: Int
    public let changingByteIndices: [Int]
    public let confidence: Double

    public init(cmdHex: String, matchedMarkers: Int, totalMarkers: Int, changingByteIndices: [Int], confidence: Double) {
        self.cmdHex = cmdHex
        self.matchedMarkers = matchedMarkers
        self.totalMarkers = totalMarkers
        self.changingByteIndices = changingByteIndices
        self.confidence = confidence
    }
}

/// Listen-only frame recorder for discovering unsolicited wear-status notifications.
/// Mode `0600`, max 5 MB, auto-stops after 10 minutes, NEVER sends any Bluetooth command.
public final class WearCaptureRecorder: @unchecked Sendable {
    public let fileURL: URL
    public let maxBytes: Int
    public let maxDurationSeconds: TimeInterval
    private let startedAt: Date
    private var bytesWritten: Int = 0
    private var stopped: Bool = false
    private let queue = DispatchQueue(label: "com.nothingpilot.wearcapture")

    public init(directory: URL, modelName: String, maxBytes: Int = 5 * 1024 * 1024, maxDurationSeconds: TimeInterval = 600) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeModel = modelName
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let ts = Int(Date().timeIntervalSince1970)
        self.fileURL = directory.appendingPathComponent("\(safeModel.isEmpty ? "buds" : safeModel)-\(ts).jsonl")
        self.maxBytes = maxBytes
        self.maxDurationSeconds = maxDurationSeconds
        self.startedAt = Date()
        fm.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
    }

    public var isActive: Bool {
        queue.sync { !stopped && Date().timeIntervalSince(startedAt) < maxDurationSeconds && bytesWritten < maxBytes }
    }

    public func recordFrame(_ frame: NothingFrame, at now: Date = Date()) {
        let cmdHex = String(format: "0x%04X", frame.command)
        let payloadHex = frame.payload.map { String(format: "%02x", $0) }.joined()
        append(CapturedFrameRecord(ts: now.timeIntervalSince1970, kind: "frame", cmdHex: cmdHex, payloadHex: payloadHex))
    }

    public func recordMarker(_ label: String, at now: Date = Date()) {
        append(CapturedFrameRecord(ts: now.timeIntervalSince1970, kind: "marker", marker: label))
    }

    public func stop() {
        queue.sync { stopped = true }
    }

    private func append(_ rec: CapturedFrameRecord) {
        queue.async {
            guard !self.stopped else { return }
            if Date().timeIntervalSince(self.startedAt) >= self.maxDurationSeconds || self.bytesWritten >= self.maxBytes {
                self.stopped = true
                return
            }
            guard let data = try? JSONEncoder().encode(rec) else { return }
            var line = data
            line.append(0x0A)
            if self.bytesWritten + line.count > self.maxBytes {
                self.stopped = true
                return
            }
            if let fh = try? FileHandle(forWritingTo: self.fileURL) {
                defer { try? fh.close() }
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: line)
                self.bytesWritten += line.count
            }
        }
    }
}

/// Pure analyzer that correlates captured frames against user in-ear / out-of-ear markers.
public enum WearCaptureAnalyzer {
    public static func parseJSONL(_ content: String) -> [CapturedFrameRecord] {
        let dec = JSONDecoder()
        return content.split(separator: "\n").compactMap { line in
            try? dec.decode(CapturedFrameRecord.self, from: Data(line.utf8))
        }
    }

    public static func analyze(records: [CapturedFrameRecord], windowSeconds: Double = 2.0) -> [WearCandidate] {
        let markers = records.filter { $0.kind == "marker" }
        let frames = records.filter { $0.kind == "frame" && $0.cmdHex != nil && $0.payloadHex != nil }
        guard !markers.isEmpty, !frames.isEmpty else { return [] }

        var byCmd: [String: [CapturedFrameRecord]] = [:]
        for f in frames {
            if let cmd = f.cmdHex { byCmd[cmd, default: []].append(f) }
        }

        var results: [WearCandidate] = []
        for (cmd, cmdFrames) in byCmd {
            var matched = 0
            var matchedPayloads: [[UInt8]] = []
            for m in markers {
                let near = cmdFrames.filter { abs($0.ts - m.ts) <= windowSeconds }
                if let closest = near.min(by: { abs($0.ts - m.ts) < abs($1.ts - m.ts) }) {
                    matched += 1
                    matchedPayloads.append(hexToBytes(closest.payloadHex ?? ""))
                }
            }
            guard matched > 0 else { continue }
            let changing = findChangingByteIndices(matchedPayloads)
            let matchRatio = Double(matched) / Double(markers.count)
            let changeBonus = changing.isEmpty ? 0.0 : 0.25
            let confidence = min(1.0, matchRatio * 0.75 + changeBonus)
            results.append(WearCandidate(
                cmdHex: cmd,
                matchedMarkers: matched,
                totalMarkers: markers.count,
                changingByteIndices: changing,
                confidence: confidence
            ))
        }

        return results.sorted {
            if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
            return $0.cmdHex < $1.cmdHex
        }
    }

    private static func hexToBytes(_ hex: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let b = UInt8(hex[idx..<next], radix: 16) {
                bytes.append(b)
            }
            idx = next
        }
        return bytes
    }

    private static func findChangingByteIndices(_ payloads: [[UInt8]]) -> [Int] {
        guard let first = payloads.first, payloads.count >= 2 else { return [] }
        let minLen = payloads.map(\.count).min() ?? 0
        var indices: [Int] = []
        for i in 0..<minLen {
            let base = first[i]
            if payloads.contains(where: { $0[i] != base }) {
                indices.append(i)
            }
        }
        return indices
    }
}
