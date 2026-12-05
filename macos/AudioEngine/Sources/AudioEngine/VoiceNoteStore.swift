import Foundation

/// Phase 5.1: Sound pack preference (`Pilot` synthesized tactile clicks vs `Classic` vs `Off`).
public enum EarconPackStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case pilot = "PILOT"
    case classic = "CLASSIC"
    case off = "OFF"

    public var id: String { rawValue }
}

/// Phase 5.2: Pure voice-note routing decision.
/// CRITICAL SAFETY RULE: Voice notes NEVER approve or deny pending approvals, even if the note text
/// literally says "approve", "yes", or "go ahead". At most, when `routeToAgent == true`, the text
/// is forwarded as steering text only.
public enum VoiceNoteAction: Equatable, Sendable {
    case saveOnly(String)
    case saveAndSteer(String)
}

public enum VoiceNoteRouter {
    public static func route(transcript: String, sendToAgentEnabled: Bool) -> VoiceNoteAction? {
        let clean = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return sendToAgentEnabled ? .saveAndSteer(clean) : .saveOnly(clean)
    }
}

/// Local-only daily Markdown voice notes store (`dir 0700`, `file 0600`, audio never kept).
public final class VoiceNoteStore: @unchecked Sendable {
    public let notesDirectory: URL

    public init(notesDirectory: URL? = nil) {
        if let notesDirectory {
            self.notesDirectory = notesDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("NothingPilot", isDirectory: true)
            self.notesDirectory = base.appendingPathComponent("notes", isDirectory: true)
        }
    }

    @discardableResult
    public func append(text: String, at now: Date = Date()) -> URL? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: notesDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: notesDirectory.path)

        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm"

        let fileURL = notesDirectory.appendingPathComponent("\(dayFmt.string(from: now)).md")
        let line = "- \(timeFmt.string(from: now)) · \(clean)\n"
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: Data(line.utf8), attributes: [.posixPermissions: 0o600])
        } else if let fh = try? FileHandle(forWritingTo: fileURL) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: Data(line.utf8))
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
        return fileURL
    }

    public func readToday(now: Date = Date()) -> String {
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        let fileURL = notesDirectory.appendingPathComponent("\(dayFmt.string(from: now)).md")
        return (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    }
}
