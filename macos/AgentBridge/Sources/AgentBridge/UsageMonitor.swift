import Foundation

// MARK: - Earshot 1.4 ("How much is left"): Local-Only Claude & Codex Usage Monitor
// Zero network calls. Zero message text retained.

public enum DormantPillRightMode: String, Codable, CaseIterable, Equatable, Sendable {
    case battery = "Battery"
    case usage = "Usage"
    case auto = "Auto"
}

public struct UsageWindow: Codable, Equatable, Sendable {
    public let usedPercentage: Double
    public let resetsAt: Date?
    public let windowMinutes: Int?

    public init(usedPercentage: Double, resetsAt: Date? = nil, windowMinutes: Int? = nil) {
        self.usedPercentage = max(0, min(100, usedPercentage))
        self.resetsAt = resetsAt
        self.windowMinutes = windowMinutes
    }

    public func isReset(at now: Date = Date()) -> Bool {
        guard let resetsAt else { return false }
        return now >= resetsAt
    }

    public func effectivePercentage(at now: Date = Date()) -> Double {
        isReset(at: now) ? 0.0 : usedPercentage
    }

    public func isStale(observedAt: Date, at now: Date = Date()) -> Bool {
        guard !isReset(at: now) else { return false }
        return now.timeIntervalSince(observedAt) > 1800.0 // > 30 min
    }

    /// 4-segment Nothing dot-matrix style bar (`▮▮▮▯`).
    public func fourSegmentBar(at now: Date = Date()) -> String {
        let pct = effectivePercentage(at: now)
        let filled: Int
        if pct >= 87.5 { filled = 4 }
        else if pct >= 62.5 { filled = 3 }
        else if pct >= 37.5 { filled = 2 }
        else if pct >= 12.5 { filled = 1 }
        else { filled = 0 }
        return String(repeating: "▮", count: filled) + String(repeating: "▯", count: 4 - filled)
    }

    public func resetDisplayLabel(isWeekly: Bool = false, at now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        if now >= resetsAt { return "reset" }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        if isWeekly {
            df.dateFormat = "EEE"
        } else {
            df.dateFormat = "h:mm a"
        }
        return "resets \(df.string(from: resetsAt).lowercased())"
    }
}

/// Strictly allowlisted Claude Code `statusLine` reading — NEVER stores message text or full paths.
public struct ClaudeStatuslineSnapshot: Codable, Equatable, Sendable {
    public let fiveHour: UsageWindow?
    public let sevenDay: UsageWindow?
    public let contextUsedPercentage: Double?
    public let totalCostUSDEstimate: Double?
    public let sessionID: String?
    /// Basename ONLY of `workspace.project_dir` (never full path).
    public let projectBasename: String?
    public let promptCacheExpiresAt: Date?
    public let observedAt: Date

    public init(
        fiveHour: UsageWindow? = nil,
        sevenDay: UsageWindow? = nil,
        contextUsedPercentage: Double? = nil,
        totalCostUSDEstimate: Double? = nil,
        sessionID: String? = nil,
        projectBasename: String? = nil,
        promptCacheExpiresAt: Date? = nil,
        observedAt: Date = Date()
    ) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.contextUsedPercentage = contextUsedPercentage.map { max(0, min(100, $0)) }
        self.totalCostUSDEstimate = totalCostUSDEstimate
        self.sessionID = sessionID
        self.projectBasename = projectBasename
        self.promptCacheExpiresAt = promptCacheExpiresAt
        self.observedAt = observedAt
    }
}

/// Strictly allowlisted Codex CLI `rate_limits` reading — NEVER stores message content.
public struct CodexUsageSnapshot: Codable, Equatable, Sendable {
    public let fiveHour: UsageWindow?
    public let sevenDay: UsageWindow?
    public let observedAt: Date

    public init(fiveHour: UsageWindow? = nil, sevenDay: UsageWindow? = nil, observedAt: Date = Date()) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.observedAt = observedAt
    }
}

/// Combined usage payload served in `/v1/state`, Mac notch, phone UI, and `earshot usage`.
public struct UsageAggregateSnapshot: Codable, Equatable, Sendable {
    public var claude: ClaudeStatuslineSnapshot?
    public var codex: CodexUsageSnapshot?
    public var codexFormatUnavailable: Bool
    public var sessionContextByID: [String: Double]

    public init(
        claude: ClaudeStatuslineSnapshot? = nil,
        codex: CodexUsageSnapshot? = nil,
        codexFormatUnavailable: Bool = false,
        sessionContextByID: [String: Double] = [:]
    ) {
        self.claude = claude
        self.codex = codex
        self.codexFormatUnavailable = codexFormatUnavailable
        self.sessionContextByID = sessionContextByID
    }

    /// Returns the highest active 5-hour window (`"C"` for Claude, `"X"` for Codex) for the dormant pill.
    public func highestFiveHour(at now: Date = Date()) -> (code: String, percent: Double, isStale: Bool)? {
        var best: (code: String, percent: Double, isStale: Bool)? = nil
        if let c = claude, let w = c.fiveHour {
            let pct = w.effectivePercentage(at: now)
            best = ("C", pct, w.isStale(observedAt: c.observedAt, at: now))
        }
        if let x = codex, !codexFormatUnavailable, let w = x.fiveHour {
            let pct = w.effectivePercentage(at: now)
            if best == nil || pct > best!.percent {
                best = ("X", pct, w.isStale(observedAt: x.observedAt, at: now))
            }
        }
        return best
    }

    public func anyFiveHourAtOrAbove(_ threshold: Double, at now: Date = Date()) -> Bool {
        if let c = claude?.fiveHour, c.effectivePercentage(at: now) >= threshold { return true }
        if !codexFormatUnavailable, let x = codex?.fiveHour, x.effectivePercentage(at: now) >= threshold { return true }
        return false
    }

    /// Numbers-only 4-line summary for phone/widget & CLI (zero repo names).
    public func formattedLines(at now: Date = Date()) -> [String] {
        var lines: [String] = []
        if let c = claude {
            if let w5 = c.fiveHour {
                lines.append(Self.formatRow(provider: "CLAUDE", window: "5H", data: w5, observedAt: c.observedAt, isWeekly: false, now: now))
            }
            if let w7 = c.sevenDay {
                lines.append(Self.formatRow(provider: "      ", window: "WK", data: w7, observedAt: c.observedAt, isWeekly: true, now: now))
            }
        }
        if codexFormatUnavailable {
            lines.append("CODEX    unavailable (format changed)")
        } else if let x = codex {
            if let w5 = x.fiveHour {
                lines.append(Self.formatRow(provider: "CODEX ", window: "5H", data: w5, observedAt: x.observedAt, isWeekly: false, now: now))
            }
            if let w7 = x.sevenDay {
                lines.append(Self.formatRow(provider: "      ", window: "WK", data: w7, observedAt: x.observedAt, isWeekly: true, now: now))
            }
        }
        return lines
    }

    public static func formatStaleAge(observedAt: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "h:mm a"
        return "as of \(df.string(from: observedAt).lowercased())"
    }

    private static func formatRow(
        provider: String,
        window: String,
        data: UsageWindow,
        observedAt: Date,
        isWeekly: Bool,
        now: Date
    ) -> String {
        let bar = data.fourSegmentBar(at: now)
        let pctInt = Int(data.effectivePercentage(at: now).rounded())
        let pctStr = String(format: "%3d%%", pctInt)
        let suffix: String
        if data.isReset(at: now) {
            suffix = "reset"
        } else if data.isStale(observedAt: observedAt, at: now) {
            suffix = formatStaleAge(observedAt: observedAt)
        } else {
            suffix = data.resetDisplayLabel(isWeekly: isWeekly, at: now) ?? ""
        }
        return "\(provider)   \(window)  \(bar) \(pctStr)\(suffix.isEmpty ? "" : "   \(suffix)")"
    }
}

// MARK: - U1: Strict Claude Statusline Parser

public enum ClaudeStatuslineParser {
    /// Parses Claude Code `statusLine` stdin JSON, keeping ONLY the 6 allowlisted fields.
    /// Any extra keys (messages, prompts, transcripts, env) are immediately discarded.
    public static func parse(_ data: Data, now: Date = Date()) -> ClaudeStatuslineSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var fiveHour: UsageWindow? = nil
        var sevenDay: UsageWindow? = nil
        if let rl = root["rate_limits"] as? [String: Any] {
            if let fh = rl["five_hour"] as? [String: Any], let pct = parseDouble(fh["used_percentage"]) {
                let resetDate = parseEpochDate(fh["resets_at"])
                fiveHour = UsageWindow(usedPercentage: pct, resetsAt: resetDate, windowMinutes: 300)
            }
            if let sd = rl["seven_day"] as? [String: Any], let pct = parseDouble(sd["used_percentage"]) {
                let resetDate = parseEpochDate(sd["resets_at"])
                sevenDay = UsageWindow(usedPercentage: pct, resetsAt: resetDate, windowMinutes: 10080)
            }
        }

        let ctxPct: Double? = (root["context_window"] as? [String: Any]).flatMap { parseDouble($0["used_percentage"]) }
        let costUSD: Double? = (root["cost"] as? [String: Any]).flatMap { parseDouble($0["total_cost_usd"]) }
        let sessionID: String? = (root["session_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectBasename: String? = (root["workspace"] as? [String: Any])
            .flatMap { $0["project_dir"] as? String }
            .map { URL(fileURLWithPath: $0).lastPathComponent }
            .flatMap { $0.isEmpty ? nil : $0 }
        let cacheExp: Date? = (root["prompt_cache"] as? [String: Any]).flatMap { parseEpochDate($0["expires_at"]) }

        return ClaudeStatuslineSnapshot(
            fiveHour: fiveHour,
            sevenDay: sevenDay,
            contextUsedPercentage: ctxPct,
            totalCostUSDEstimate: costUSD,
            sessionID: (sessionID?.isEmpty == false) ? sessionID : nil,
            projectBasename: projectBasename,
            promptCacheExpiresAt: cacheExp,
            observedAt: now
        )
    }

    /// Formats the compact status line printed by `earshot statusline`: `5h 34% · wk 12% · ctx 61%`.
    public static func formatStatusLine(_ snap: ClaudeStatuslineSnapshot, now: Date = Date()) -> String {
        var parts: [String] = []
        if let fh = snap.fiveHour {
            parts.append("5h \(Int(fh.effectivePercentage(at: now).rounded()))%")
        }
        if let sd = snap.sevenDay {
            parts.append("wk \(Int(sd.effectivePercentage(at: now).rounded()))%")
        }
        if let ctx = snap.contextUsedPercentage {
            parts.append("ctx \(Int(ctx.rounded()))%")
        }
        return parts.joined(separator: " · ")
    }

    private static func parseDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func parseEpochDate(_ any: Any?) -> Date? {
        guard let secs = parseDouble(any), secs > 1_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: secs)
    }
}

// MARK: - U1: Defensive Codex Session Log Parser (Last 64 KB only, Fails Closed After 3 Failures)

public enum CodexUsageParser {
    public static let maxTailBytes: Int = 64 * 1024

    /// Scans backwards through the tail bytes of a Codex `.jsonl` log for the last line containing `"rate_limits"`,
    /// decoding ONLY `primary` and `secondary` rate-limit windows. Never keeps message text.
    public static func parseTailBytes(_ data: Data, now: Date = Date()) -> CodexUsageSnapshot? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let lines = text.split(whereSeparator: \.isNewline)
        for rawLine in lines.reversed() {
            guard rawLine.contains("\"rate_limits\"") else { continue }
            guard let lineData = String(rawLine).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let rl = extractRateLimitsObject(from: obj) {
                let primary = parseWindow(rl["primary"] as? [String: Any])
                let secondary = parseWindow(rl["secondary"] as? [String: Any])
                if primary != nil || secondary != nil {
                    return CodexUsageSnapshot(fiveHour: primary, sevenDay: secondary, observedAt: now)
                }
            }
        }
        return nil
    }

    private static let lastFullWalkLock = NSLock()
    private nonisolated(unsafe) static var lastFullWalkAt: Date = .distantPast

    /// Reads ONLY the last 64 KB of the newest `.jsonl` file under `sessionsRoot`.
    /// Bug 0.4: Only inspects today's and yesterday's `YYYY/MM/DD` folders; falls back to a full walk
    /// at most once per hour and only if both folders are empty.
    public static func readNewestSessionTail(sessionsRoot: URL, now: Date = Date()) -> Data? {
        let fm = FileManager.default
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy/MM/dd"

        let todayDir = sessionsRoot.appendingPathComponent(df.string(from: now), isDirectory: true)
        let yesterdayDir = sessionsRoot.appendingPathComponent(df.string(from: now.addingTimeInterval(-86400)), isDirectory: true)

        func newestJSONL(in dir: URL, recursive: Bool) -> (url: URL, mtime: Date)? {
            guard fm.fileExists(atPath: dir.path) else { return nil }
            var bestURL: URL? = nil
            var bestDate: Date = .distantPast
            if recursive {
                guard let enumerator = fm.enumerator(
                    at: dir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { return nil }
                for case let url as URL in enumerator {
                    guard url.pathExtension.lowercased() == "jsonl" else { continue }
                    let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                    guard vals?.isRegularFile == true else { continue }
                    let mtime = vals?.contentModificationDate ?? .distantPast
                    if mtime > bestDate {
                        bestDate = mtime
                        bestURL = url
                    }
                }
            } else {
                guard let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { return nil }
                for url in items where url.pathExtension.lowercased() == "jsonl" {
                    let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                    guard vals?.isRegularFile == true else { continue }
                    let mtime = vals?.contentModificationDate ?? .distantPast
                    if mtime > bestDate {
                        bestDate = mtime
                        bestURL = url
                    }
                }
            }
            return bestURL.map { ($0, bestDate) }
        }

        var candidate = newestJSONL(in: todayDir, recursive: false)
        if let y = newestJSONL(in: yesterdayDir, recursive: false) {
            if candidate == nil || y.mtime > candidate!.mtime {
                candidate = y
            }
        }
        if candidate == nil {
            let shouldWalk: Bool = {
                lastFullWalkLock.lock()
                defer { lastFullWalkLock.unlock() }
                if now.timeIntervalSince(lastFullWalkAt) >= 3600 {
                    lastFullWalkAt = now
                    return true
                }
                return false
            }()
            if shouldWalk {
                candidate = newestJSONL(in: sessionsRoot, recursive: true)
            }
        }

        guard let fileURL = candidate?.url, let fh = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        let offset = fileSize > UInt64(maxTailBytes) ? fileSize - UInt64(maxTailBytes) : 0
        try? fh.seek(toOffset: offset)
        return try? fh.readToEnd()
    }

    private static func extractRateLimitsObject(from dict: [String: Any]) -> [String: Any]? {
        if let rl = dict["rate_limits"] as? [String: Any] { return rl }
        if let payload = dict["payload"] as? [String: Any] {
            if let rl = payload["rate_limits"] as? [String: Any] { return rl }
            if let info = payload["info"] as? [String: Any], let rl = info["rate_limits"] as? [String: Any] { return rl }
        }
        return nil
    }

    private static func parseWindow(_ dict: [String: Any]?) -> UsageWindow? {
        guard let dict else { return nil }
        let pct: Double?
        if let d = dict["used_percent"] as? Double { pct = d }
        else if let i = dict["used_percent"] as? Int { pct = Double(i) }
        else if let n = dict["used_percent"] as? NSNumber { pct = n.doubleValue }
        else { pct = nil }
        guard let validPct = pct else { return nil }

        let mins = dict["window_minutes"] as? Int
        var resetDate: Date? = nil
        if let secs = (dict["resets_at"] as? Double) ?? (dict["resets_at"] as? Int).map(Double.init), secs > 1_000_000_000 {
            resetDate = Date(timeIntervalSince1970: secs)
        } else if let iso = dict["resets_at"] as? String {
            resetDate = ISO8601DateFormatter().date(from: iso)
        }
        return UsageWindow(usedPercentage: validPct, resetsAt: resetDate, windowMinutes: mins)
    }
}

/// Fail-closed Codex usage watcher: after 3 consecutive decode failures, marks unavailable and stops retrying.
public final class CodexUsageWatcher: @unchecked Sendable {
    public let sessionsRoot: URL
    public private(set) var consecutiveFailures: Int = 0
    public private(set) var isFormatUnavailable: Bool = false
    public private(set) var latestSnapshot: CodexUsageSnapshot? = nil

    public init(sessionsRoot: URL? = nil) {
        self.sessionsRoot = sessionsRoot
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    /// Evaluates raw tail bytes (unit-testable). Fails closed after 3 consecutive decode failures.
    @discardableResult
    public func ingestTailBytes(_ tail: Data, now: Date = Date()) -> CodexUsageSnapshot? {
        guard !isFormatUnavailable else { return nil }
        if let parsed = CodexUsageParser.parseTailBytes(tail, now: now) {
            consecutiveFailures = 0
            latestSnapshot = parsed
            return parsed
        }
        consecutiveFailures += 1
        if consecutiveFailures >= 3 {
            isFormatUnavailable = true
            latestSnapshot = nil
        }
        return nil
    }

    @discardableResult
    public func pollDisk(now: Date = Date()) -> CodexUsageSnapshot? {
        guard !isFormatUnavailable else { return nil }
        guard let tail = CodexUsageParser.readNewestSessionTail(sessionsRoot: sessionsRoot) else {
            return latestSnapshot
        }
        return ingestTailBytes(tail, now: now)
    }
}

// MARK: - U1: Claude `statusLine` Installer / Wrapper / Byte-for-Byte Uninstaller

public enum ClaudeStatuslineInstallState: Equatable, Sendable {
    case notInstalled
    case installedDirect
    case installedWrapped(originalCommand: String)
    case existingThirdParty(command: String)
}

public enum ClaudeStatuslineInstaller {
    /// Inspects `~/.claude/settings.json` to see if `statusLine` is already configured.
    public static func inspect(settingsURL: URL) -> ClaudeStatuslineInstallState {
        guard let data = try? Data(contentsOf: settingsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sl = root["statusLine"] as? [String: Any],
              let cmd = sl["command"] as? String, !cmd.isEmpty else {
            return .notInstalled
        }
        if cmd.contains("statusline --wrap ") {
            return .installedWrapped(originalCommand: cmd)
        }
        if cmd.contains("earshot statusline") || cmd.contains("pilot statusline") {
            return .installedDirect
        }
        return .existingThirdParty(command: cmd)
    }

    /// Installs Earshot `statusline` (or `--wrap '<existing>'` when `wrapExisting == true`),
    /// Bugs 0.1, 0.2, 0.3:
    /// - Refuses to touch `settings.json` if it exists and is not valid JSON (zero data loss).
    /// - Saves the previous `statusLine` value separately so `uninstall` preserves all keys/hooks added later.
    /// - Writes with `.prettyPrinted` + `.withoutEscapingSlashes` (no `.sortedKeys` churn).
    @discardableResult
    public static func install(
        settingsURL: URL,
        backupURL: URL,
        earshotBinaryPath: String,
        wrapExisting: Bool = false
    ) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let hadOriginal = fm.fileExists(atPath: settingsURL.path)
        var root: [String: Any] = [:]
        if hadOriginal {
            let originalData = try Data(contentsOf: settingsURL)
            guard let parsed = try? JSONSerialization.jsonObject(with: originalData) as? [String: Any] else {
                throw NSError(domain: "ClaudeStatuslineInstaller", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "settings.json isn't valid JSON — Earshot didn't touch it."
                ])
            }
            root = parsed
            // Keep a timestamped raw safety copy (last-resort only, never used to overwrite later edits)
            let stamp = Int(Date().timeIntervalSince1970)
            let rawSafetyCopy = settingsURL.deletingLastPathComponent()
                .appendingPathComponent("settings.json.earshot-backup-\(stamp)")
            try? originalData.write(to: rawSafetyCopy, options: .atomic)
        }

        // Record ONLY the previous `statusLine` value (or absent) in `backupURL` if not already saved.
        if !fm.fileExists(atPath: backupURL.path) {
            var meta: [String: Any] = ["hadPreviousStatusLine": false]
            if let prevSL = root["statusLine"] {
                meta["hadPreviousStatusLine"] = true
                meta["previousStatusLine"] = prevSL
            }
            let metaData = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .withoutEscapingSlashes])
            try metaData.write(to: backupURL, options: .atomic)
        }

        let command: String
        if let existing = (root["statusLine"] as? [String: Any])?["command"] as? String,
           !existing.isEmpty,
           !existing.contains("earshot statusline"),
           !existing.contains("pilot statusline") {
            guard wrapExisting else {
                throw NSError(domain: "ClaudeStatuslineInstaller", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Existing statusLine found; use wrap mode."
                ])
            }
            let escaped = existing.replacingOccurrences(of: "'", with: "'\\''")
            command = "\(earshotBinaryPath) statusline --wrap '\(escaped)'"
        } else {
            command = "\(earshotBinaryPath) statusline"
        }

        root["statusLine"] = [
            "type": "command",
            "command": command
        ]
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try out.write(to: settingsURL, options: .atomic)
        return command
    }

    /// Bug 0.2: Reads current `settings.json` and restores ONLY the `statusLine` key to its backed-up value
    /// (or removes it if absent originally) so any hooks/edits added since install are preserved intact.
    public static func uninstall(settingsURL: URL, backupURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: settingsURL.path) else {
            try? fm.removeItem(atPath: backupURL.path)
            return
        }
        let currentData = try Data(contentsOf: settingsURL)
        guard var root = try? JSONSerialization.jsonObject(with: currentData) as? [String: Any] else {
            throw NSError(domain: "ClaudeStatuslineInstaller", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "settings.json isn't valid JSON — Earshot didn't touch it."
            ])
        }

        if fm.fileExists(atPath: backupURL.path),
           let metaData = try? Data(contentsOf: backupURL),
           let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
           meta["hadPreviousStatusLine"] != nil {
            if (meta["hadPreviousStatusLine"] as? Bool) == true, let prev = meta["previousStatusLine"] {
                root["statusLine"] = prev
            } else {
                root.removeValue(forKey: "statusLine")
            }
        } else {
            root.removeValue(forKey: "statusLine")
        }

        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try out.write(to: settingsURL, options: .atomic)
        try? fm.removeItem(at: backupURL)
    }
}

// MARK: - U3: Pace Prediction & Calm Threshold Warnings

public struct UsageWarningEvent: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case paceWarning
        case threshold80
        case threshold95
        case limited100
        case resetBack
        case weekly80

        /// Bug 0.5 priority order: limited100 > threshold95 > paceWarning > threshold80 > weekly80 > resetBack
        public var priorityRank: Int {
            switch self {
            case .limited100: return 6
            case .threshold95: return 5
            case .paceWarning: return 4
            case .threshold80: return 3
            case .weekly80: return 2
            case .resetBack: return 1
            }
        }
    }
    public let provider: String // "Claude" | "Codex"
    public let kind: Kind
    public let message: String
    public let earcon: String // "arrive.safe" | "done" | ""
    public let switchToCodexHint: Bool

    public init(provider: String, kind: Kind, message: String, earcon: String, switchToCodexHint: Bool = false) {
        self.provider = provider
        self.kind = kind
        self.message = message
        self.earcon = earcon
        self.switchToCodexHint = switchToCodexHint
    }
}

public final class UsagePaceWarningEngine: @unchecked Sendable {
    private struct Sample {
        let time: Date
        let pct: Double
    }
    private var samplesByProvider: [String: [Sample]] = [:]
    private var lastResetEpochByProvider: [String: Int] = [:]
    private var firedKeys: Set<String> = []
    private var hitLimitResetEpochByProvider: [String: Int] = [:]
    private var lastWeeklyWarningDayByProvider: [String: String] = [:]

    public init() {}

    /// Fits a linear burn rate over the last 30 minutes of samples.
    /// Returns predicted timestamp when 100% will be reached if burn rate > 0.
    public func predictHit100Time(provider: String, now: Date = Date()) -> Date? {
        guard let list = samplesByProvider[provider], list.count >= 2 else { return nil }
        let cutoff = now.addingTimeInterval(-1800)
        let recent = list.filter { $0.time >= cutoff }
        guard recent.count >= 2, let first = recent.first, let last = recent.last else { return nil }
        let dt = last.time.timeIntervalSince(first.time)
        let dp = last.pct - first.pct
        guard dt >= 60, dp > 0.5 else { return nil } // need >= 1 min span and meaningful burn
        let ratePerSec = dp / dt
        let remaining = max(0, 100.0 - last.pct)
        return last.time.addingTimeInterval(remaining / ratePerSec)
    }

    public func evaluate(
        provider: String,
        fiveHour: UsageWindow?,
        sevenDay: UsageWindow?,
        codexFiveHourPercent: Double? = nil,
        resetPingEnabled: Bool = false,
        now: Date = Date()
    ) -> [UsageWarningEvent] {
        var events: [UsageWarningEvent] = []

        if let w5 = fiveHour {
            let cycleKey = w5.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "none"
            let pct = w5.effectivePercentage(at: now)

            // Reset ping: if a previously-hit window just reset
            if w5.isReset(at: now), let prevReset = hitLimitResetEpochByProvider[provider],
               let curReset = w5.resetsAt.map({ Int($0.timeIntervalSince1970) }), prevReset == curReset {
                hitLimitResetEpochByProvider.removeValue(forKey: provider)
                if resetPingEnabled {
                    events.append(UsageWarningEvent(
                        provider: provider,
                        kind: .resetBack,
                        message: "\(provider) is back",
                        earcon: "done",
                        switchToCodexHint: false
                    ))
                }
            }

            if !w5.isReset(at: now) {
                // Bug 0.6: Clear provider samples whenever its 5-hour resets_at changes so burn rate never spans two windows.
                if let r = w5.resetsAt {
                    let epoch = Int(r.timeIntervalSince1970)
                    if let prev = lastResetEpochByProvider[provider], abs(prev - epoch) > 60 {
                        samplesByProvider[provider] = []
                    }
                    lastResetEpochByProvider[provider] = epoch
                }
                var arr = samplesByProvider[provider, default: []]
                arr.append(Sample(time: now, pct: pct))
                let cutoff = now.addingTimeInterval(-1800)
                arr.removeAll { $0.time < cutoff }
                samplesByProvider[provider] = arr

                // 100% limited
                if pct >= 100.0 {
                    let k = "\(provider)-100-\(cycleKey)"
                    if !firedKeys.contains(k) {
                        firedKeys.insert(k)
                        if let r = w5.resetsAt { hitLimitResetEpochByProvider[provider] = Int(r.timeIntervalSince1970) }
                        let switchHint = (provider == "Claude") && ((codexFiveHourPercent ?? 100.0) < 50.0)
                        let resetText = Self.formatLimitReset(resetsAt: w5.resetsAt, now: now)
                        events.append(UsageWarningEvent(
                            provider: provider,
                            kind: .limited100,
                            message: "\(provider) limited · \(resetText)",
                            earcon: "arrive.safe",
                            switchToCodexHint: switchHint
                        ))
                    }
                } else if pct >= 95.0 {
                    let k = "\(provider)-95-\(cycleKey)"
                    if !firedKeys.contains(k) {
                        firedKeys.insert(k)
                        if let r = w5.resetsAt { hitLimitResetEpochByProvider[provider] = Int(r.timeIntervalSince1970) }
                        events.append(UsageWarningEvent(
                            provider: provider,
                            kind: .threshold95,
                            message: "\(provider) 5-hour usage at \(Int(pct.rounded()))%.",
                            earcon: "arrive.safe",
                            switchToCodexHint: false
                        ))
                    }
                } else if pct >= 80.0 {
                    let k = "\(provider)-80-\(cycleKey)"
                    if !firedKeys.contains(k) {
                        firedKeys.insert(k)
                        events.append(UsageWarningEvent(
                            provider: provider,
                            kind: .threshold80,
                            message: "\(provider) 5-hour usage at \(Int(pct.rounded()))%.",
                            earcon: "arrive.safe",
                            switchToCodexHint: false
                        ))
                    }
                }

                // Pace prediction: warn once per reset cycle if predicted 100% is BEFORE resets_at
                if pct < 95.0, let resetsAt = w5.resetsAt,
                   let hitTime = predictHit100Time(provider: provider, now: now),
                   hitTime < resetsAt.addingTimeInterval(-300) { // at least 5m early
                    let k = "\(provider)-pace-\(cycleKey)"
                    if !firedKeys.contains(k) {
                        firedKeys.insert(k)
                        let earlySecs = Int(resetsAt.timeIntervalSince(hitTime))
                        let hitStr = Self.formatClock(hitTime)
                        let earlyStr = Self.formatDuration(seconds: earlySecs)
                        events.append(UsageWarningEvent(
                            provider: provider,
                            kind: .paceWarning,
                            message: "\(provider): at this pace you'll hit the 5-hour limit around \(hitStr), \(earlyStr) before it resets.",
                            earcon: "arrive.safe",
                            switchToCodexHint: false
                        ))
                    }
                }
            }
        }

        // Weekly >= 80%: once per day
        if let w7 = sevenDay, !w7.isReset(at: now), w7.effectivePercentage(at: now) >= 80.0 {
            let dayStr = Self.dayKey(now)
            if lastWeeklyWarningDayByProvider[provider] != dayStr {
                lastWeeklyWarningDayByProvider[provider] = dayStr
                let left = max(0, Int((100.0 - w7.effectivePercentage(at: now)).rounded()))
                let resetDay = w7.resetsAt.map { Self.weekdayName($0) } ?? "soon"
                events.append(UsageWarningEvent(
                    provider: provider,
                    kind: .weekly80,
                    message: "\(left)% of the week left, resets \(resetDay).",
                    earcon: "arrive.safe",
                    switchToCodexHint: false
                ))
            }
        }

        return events
    }

    private static func formatClock(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "h:mm a"
        return df.string(from: d).lowercased()
    }

    private static func formatDuration(seconds: Int) -> String {
        let mins = max(1, seconds / 60)
        let h = mins / 60
        let m = mins % 60
        if h > 0 && m > 0 { return "\(h) h \(m) m" }
        if h > 0 { return "\(h) h" }
        return "\(m) m"
    }

    private static func formatLimitReset(resetsAt: Date?, now: Date) -> String {
        guard let resetsAt else { return "resets soon" }
        let rem = max(0, Int(resetsAt.timeIntervalSince(now)))
        return "resets \(formatClock(resetsAt)) (\(formatDuration(seconds: rem)))"
    }

    private static func dayKey(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: d)
    }

    private static func weekdayName(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEEE"
        return df.string(from: d)
    }
}

// MARK: - Bug 0.9: Stale-Work Guard for Keep-Awake & Awareness Watchers

public enum ActiveWorkEvaluator {
    public static let maxSessionIdleSeconds: TimeInterval = 30 * 60 // 30 min
    public static let maxApprovalAgeSeconds: TimeInterval = 2 * 3600 // 2 h

    /// Returns true ONLY if there is a fresh pending approval (< 2h old) OR a running/waiting session
    /// with a hook event in the last 30 minutes. Prevents dead/crashed terminals from holding sleep forever.
    public static func hasFreshActiveWork(
        sessions: [AgentSession],
        pendingApprovals: [PendingApproval],
        now: Date = Date()
    ) -> Bool {
        let freshApproval = pendingApprovals.contains { now.timeIntervalSince($0.createdAt) <= maxApprovalAgeSeconds }
        if freshApproval { return true }
        return sessions.contains { s in
            (s.status == .running || s.status == .waitingApproval) &&
            now.timeIntervalSince(s.updatedAt) <= maxSessionIdleSeconds
        }
    }

    public static func freshActiveSessionCount(
        sessions: [AgentSession],
        pendingApprovals: [PendingApproval],
        now: Date = Date()
    ) -> Int {
        let activeSessions = sessions.filter { s in
            (s.status == .running || s.status == .waitingApproval) &&
            now.timeIntervalSince(s.updatedAt) <= maxSessionIdleSeconds
        }
        if !activeSessions.isEmpty { return activeSessions.count }
        let freshApprovals = pendingApprovals.filter { now.timeIntervalSince($0.createdAt) <= maxApprovalAgeSeconds }
        return freshApprovals.isEmpty ? 0 : 1
    }
}

// MARK: - Local Atomic Disk Store (`usage-claude.json`)

public enum UsageDiskStore {
    public static var claudeUsageURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("usage-claude.json")
    }

    public static var statuslineBackupURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("claude-statusline-backup.json")
    }

    public static func saveClaude(_ snapshot: ClaudeStatuslineSnapshot, to url: URL = claudeUsageURL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    public static func loadClaude(from url: URL = claudeUsageURL) -> ClaudeStatuslineSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ClaudeStatuslineSnapshot.self, from: data)
    }
}
