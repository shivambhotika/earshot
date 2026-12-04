import Foundation

public struct HistoryEventRecord: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let kind: String // "started", "approved", "denied", "completed", "errored", "cli_run"
    public let humanizedSummary: String
    public let waitedSeconds: Double?
    public let durationSeconds: Double?

    public init(
        timestamp: Date = Date(),
        sessionID: String,
        agentName: String,
        repoName: String,
        kind: String,
        humanizedSummary: String,
        waitedSeconds: Double? = nil,
        durationSeconds: Double? = nil
    ) {
        self.timestamp = timestamp
        self.sessionID = sessionID
        self.agentName = agentName
        self.repoName = repoName
        self.kind = kind
        self.humanizedSummary = humanizedSummary
        self.waitedSeconds = waitedSeconds
        self.durationSeconds = durationSeconds
    }
}

public struct DailySessionSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let agentName: String
    public let repoName: String
    public let startedAt: Date
    public let durationSeconds: TimeInterval
    public let approvedCount: Int
    public let deniedCount: Int
    public let waitedSeconds: TimeInterval
}

/// Local-only JSONL daily history store (`0600` files, 14-day retention, humanized summaries only).
public final class DailyHistoryStore: @unchecked Sendable {
    public let historyDirectory: URL
    private let queue = DispatchQueue(label: "com.nothingpilot.history")
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public init(historyDirectory: URL? = nil) {
        if let historyDirectory {
            self.historyDirectory = historyDirectory
        } else {
            self.historyDirectory = PilotSecretStore.appSupportDir.appendingPathComponent("history", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.historyDirectory, withIntermediateDirectories: true)
        pruneOldFiles(keepingDays: 14)
    }

    public func fileURL(for date: Date = Date()) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return historyDirectory.appendingPathComponent("\(f.string(from: date)).jsonl")
    }

    public func append(_ record: HistoryEventRecord) {
        queue.async {
            let url = self.fileURL(for: record.timestamp)
            let fm = FileManager.default
            try? fm.createDirectory(at: self.historyDirectory, withIntermediateDirectories: true)
            guard let data = try? self.encoder.encode(record),
                  var line = String(data: data, encoding: .utf8) else { return }
            line.append("\n")
            if fm.fileExists(atPath: url.path), let fh = try? FileHandle(forWritingTo: url) {
                defer { try? fh.close() }
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: Data(line.utf8))
            } else {
                try? Data(line.utf8).write(to: url, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        }
    }

    public func loadRecords(for date: Date = Date()) -> [HistoryEventRecord] {
        queue.sync {
            let url = fileURL(for: date)
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return content
                .split(separator: "\n")
                .compactMap { line in
                    try? decoder.decode(HistoryEventRecord.self, from: Data(line.utf8))
                }
        }
    }

    public func loadTodaySessions(now: Date = Date()) -> [DailySessionSummary] {
        let records = loadRecords(for: now)
        var bySession: [String: [HistoryEventRecord]] = [:]
        for r in records {
            bySession[r.sessionID, default: []].append(r)
        }
        return bySession.compactMap { sid, list in
            guard let first = list.first else { return nil }
            let sorted = list.sorted { $0.timestamp < $1.timestamp }
            let started = sorted.first!.timestamp
            let ended = sorted.last!.timestamp
            let explicitDur = sorted.compactMap(\.durationSeconds).max() ?? 0
            let dur = max(explicitDur, ended.timeIntervalSince(started))
            let approved = list.filter { $0.kind == "approved" }.count
            let denied = list.filter { $0.kind == "denied" }.count
            let waited = list.compactMap(\.waitedSeconds).reduce(0, +)
            return DailySessionSummary(
                id: sid,
                agentName: first.agentName,
                repoName: first.repoName,
                startedAt: started,
                durationSeconds: dur,
                approvedCount: approved,
                deniedCount: denied,
                waitedSeconds: waited
            )
        }.sorted { $0.startedAt > $1.startedAt }
    }

    public func clearAll() {
        queue.sync {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: historyDirectory, includingPropertiesForKeys: nil) else { return }
            for file in files where file.pathExtension == "jsonl" {
                try? fm.removeItem(at: file)
            }
        }
    }

    public func pruneOldFiles(keepingDays: Int = 14, now: Date = Date()) {
        queue.async {
            let fm = FileManager.default
            let cutoff = Calendar.current.date(byAdding: .day, value: -keepingDays, to: now) ?? now
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.locale = Locale(identifier: "en_US_POSIX")
            guard let files = try? fm.contentsOfDirectory(at: self.historyDirectory, includingPropertiesForKeys: nil) else { return }
            for file in files where file.pathExtension == "jsonl" {
                let stem = file.deletingPathExtension().lastPathComponent
                if let fileDate = f.date(from: stem), fileDate < cutoff {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }
}
