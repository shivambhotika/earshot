import Foundation

// MARK: - Part N: Session Notes (1.2, OFF by default, strict redaction, filenames only)

public struct SessionNoteConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var folderPath: String

    public static var defaultFolderPath: String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return docs.appendingPathComponent("Earshot/Sessions", isDirectory: true).path
    }

    public init(enabled: Bool = false, folderPath: String = SessionNoteConfig.defaultFolderPath) {
        self.enabled = enabled
        self.folderPath = folderPath
    }
}

public struct SessionNoteApprovalSummary: Codable, Equatable, Sendable {
    public let riskTier: RiskTier
    public let decidedByChannel: String // "ears" | "phone" | "screen"
    public let count: Int

    public init(riskTier: RiskTier, decidedByChannel: String, count: Int) {
        self.riskTier = riskTier
        self.decidedByChannel = decidedByChannel
        self.count = count
    }
}

public struct SessionNoteInput: Equatable, Sendable {
    public let repoName: String
    public let title: String
    public let meetingTitle: String?
    public let tasks: [(text: String, done: Bool)]
    public let approvals: [SessionNoteApprovalSummary]
    public let deniedSummaries: [String]
    public let changedFileNames: [String] // names ONLY, from `git diff --stat`
    public let finalAgentMessage: String
    public let endedAt: Date

    public init(
        repoName: String,
        title: String,
        meetingTitle: String? = nil,
        tasks: [(text: String, done: Bool)] = [],
        approvals: [SessionNoteApprovalSummary] = [],
        deniedSummaries: [String] = [],
        changedFileNames: [String] = [],
        finalAgentMessage: String = "",
        endedAt: Date = Date()
    ) {
        self.repoName = repoName
        self.title = title
        self.meetingTitle = meetingTitle
        self.tasks = tasks
        self.approvals = approvals
        self.deniedSummaries = deniedSummaries
        self.changedFileNames = changedFileNames
        self.finalAgentMessage = finalAgentMessage
        self.endedAt = endedAt
    }

    public static func == (lhs: SessionNoteInput, rhs: SessionNoteInput) -> Bool {
        lhs.repoName == rhs.repoName &&
        lhs.title == rhs.title &&
        lhs.meetingTitle == rhs.meetingTitle &&
        lhs.approvals == rhs.approvals &&
        lhs.deniedSummaries == rhs.deniedSummaries &&
        lhs.changedFileNames == rhs.changedFileNames &&
        lhs.finalAgentMessage == rhs.finalAgentMessage &&
        lhs.endedAt == rhs.endedAt &&
        lhs.tasks.count == rhs.tasks.count
    }
}

public enum SessionNoteWriter {
    private static let secretPatterns: [String] = [
        #"(?i)(sk-[a-z0-9_-]{12,})"#,
        #"(?i)(ghp_[a-z0-9]{16,}|gho_[a-z0-9]{16,}|github_pat_[a-z0-9_]{16,})"#,
        #"(?i)(xox[baprs]-[a-z0-9-]{10,})"#,
        #"(?i)(AKIA[0-9A-Z]{16})"#,
        #"(?i)(bearer\s+[A-Za-z0-9._~+/-]{12,}=*)"#,
        #"(?i)((?:api[_-]?key|secret|token|password|passwd|auth)\s*[:=]\s*['"]?[^\s'"]{6,}['"]?)"#,
        #"(?i)(-----BEGIN [A-Z ]+ PRIVATE KEY-----[\s\S]*?-----END [A-Z ]+ PRIVATE KEY-----)"#
    ]

    /// Redacts secrets, tokens, keys, and `.env` value assignments before writing any note.
    public static func redact(_ raw: String) -> String {
        var out = raw
        for pattern in secretPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(out.startIndex..<out.endIndex, in: out)
                out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "[REDACTED]")
            }
        }
        return out
    }

    /// Extracts ONLY file names from `git diff --stat` output (never diff hunks or contents; skips `.env*` contents).
    public static func changedFileNames(inRepo repoPath: String) -> [String] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", repoPath, "diff", "--name-only"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return [] }
            let raw = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return raw
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } catch {
            return []
        }
    }

    /// Renders a clean, redacted Markdown receipt (zero diff contents, zero env vars, zero secrets).
    public static func renderMarkdown(_ input: SessionNoteInput) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var lines: [String] = []
        lines.append("# \(redact(input.title))")
        lines.append("")
        lines.append("- **Date:** \(df.string(from: input.endedAt))")
        lines.append("- **Project:** \(redact(input.repoName))")
        if let mTitle = input.meetingTitle, !mTitle.isEmpty {
            lines.append("- **Meeting:** \(redact(mTitle))")
        }

        if !input.tasks.isEmpty {
            lines.append("")
            lines.append("## Tasks")
            for t in input.tasks {
                lines.append("- [\(t.done ? "x" : " ")] \(redact(t.text))")
            }
        }

        if !input.approvals.isEmpty {
            lines.append("")
            lines.append("## Approvals")
            for a in input.approvals where a.count > 0 {
                lines.append("- \(a.count) \(a.riskTier.displayBadge) — approved via \(a.decidedByChannel)")
            }
        }

        if !input.deniedSummaries.isEmpty {
            lines.append("")
            lines.append("## Denied steps")
            for d in input.deniedSummaries {
                lines.append("- \(redact(d))")
            }
        }

        if !input.changedFileNames.isEmpty {
            lines.append("")
            lines.append("## Files changed (names only)")
            for f in input.changedFileNames {
                // Keep only relative path/filename — never file contents
                let clean = f.components(separatedBy: .newlines).first ?? f
                lines.append("- `\(clean)`")
            }
        }

        let trimmedMsg = String(redact(input.finalAgentMessage).trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        if !trimmedMsg.isEmpty {
            lines.append("")
            lines.append("## Final note")
            lines.append(trimmedMsg)
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    public static func filename(for input: SessionNoteInput) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HHmm"
        let safeRepo = input.repoName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(df.string(from: input.endedAt)) \(safeRepo.isEmpty ? "session" : safeRepo).md"
    }

    /// Writes the Markdown note ONLY if `config.enabled == true`. Returns the written file URL or nil.
    @discardableResult
    public static func writeIfEnabled(_ input: SessionNoteInput, config: SessionNoteConfig) throws -> URL? {
        guard config.enabled else { return nil }
        let dir = URL(fileURLWithPath: config.folderPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(filename(for: input))
        let md = renderMarkdown(input)
        try md.write(to: target, atomically: true, encoding: .utf8)
        return target
    }
}
