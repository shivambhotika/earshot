import Foundation

// MARK: - Build 1.1: 1-Click Local Git Checkpoint (`git write-tree`) & Per-Repo `.earshot.json` Guardrails

public struct GitCheckpointRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let repoPath: String
    public let repoName: String
    public let treeHash: String
    public let summary: String
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        repoPath: String,
        repoName: String,
        treeHash: String,
        summary: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.repoPath = repoPath
        self.repoName = repoName
        self.treeHash = treeHash
        self.summary = summary
        self.createdAt = createdAt
    }
}

/// Non-invasive local Git checkpoint manager using a temporary index + `git write-tree`.
/// Never pollutes `git status`, `git stash`, or commit history.
public final class GitCheckpointManager: @unchecked Sendable {
    private let lock = NSLock()
    private var checkpoints: [GitCheckpointRecord] = []
    private let maxCount: Int

    public init(maxCount: Int = 15) {
        self.maxCount = maxCount
    }

    /// Snapshots the current working tree (tracked + untracked non-ignored files) via a temporary GIT_INDEX_FILE.
    @discardableResult
    public func createCheckpoint(repoPath: String, summary: String) -> GitCheckpointRecord? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: URL(fileURLWithPath: repoPath).appendingPathComponent(".git").path) else {
            return nil
        }
        let tmpIndex = fm.temporaryDirectory.appendingPathComponent("earshot-git-idx-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmpIndex) }

        var env = ProcessInfo.processInfo.environment
        env["GIT_INDEX_FILE"] = tmpIndex.path

        // Stage current working tree into temp index only (real .git/index untouched!)
        guard runGit(["add", "-A"], cwd: repoPath, env: env).status == 0 else { return nil }
        let treeRes = runGit(["write-tree"], cwd: repoPath, env: env)
        let treeHash = treeRes.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard treeRes.status == 0, treeHash.count >= 40 else { return nil }

        let repoName = URL(fileURLWithPath: repoPath).lastPathComponent
        let rec = GitCheckpointRecord(
            repoPath: repoPath,
            repoName: repoName.isEmpty ? "repo" : repoName,
            treeHash: treeHash,
            summary: summary
        )
        lock.lock()
        checkpoints.insert(rec, at: 0)
        if checkpoints.count > maxCount {
            checkpoints = Array(checkpoints.prefix(maxCount))
        }
        lock.unlock()
        return rec
    }

    public func latestCheckpoints() -> [GitCheckpointRecord] {
        lock.lock()
        defer { lock.unlock() }
        return checkpoints
    }

    /// Restores the working tree to the exact captured `treeHash` in 1 click.
    public func restoreCheckpoint(id: String) -> (ok: Bool, message: String) {
        lock.lock()
        let target = checkpoints.first(where: { $0.id == id })
        lock.unlock()
        guard let rec = target else {
            return (false, "Checkpoint not found.")
        }
        let res = runGit(["read-tree", "--reset", "-u", rec.treeHash], cwd: rec.repoPath, env: ProcessInfo.processInfo.environment)
        if res.status == 0 {
            return (true, "Restored \(rec.repoName) to before \(rec.summary).")
        }
        return (false, "Could not restore checkpoint in \(rec.repoName).")
    }

    private func runGit(_ args: [String], cwd: String, env: [String: String]) -> (status: Int32, output: String) {
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        p.environment = env
        p.standardOutput = out
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (p.terminationStatus, text)
        } catch {
            return (-1, "")
        }
    }
}

// MARK: - Per-Repo `.earshot.json` Guardrail Loader

public struct RepoEarshotConfig: Codable, Equatable, Sendable {
    public var preset: HarnessPreset?
    public var rules: [HarnessPolicyRule]?

    public init(preset: HarnessPreset? = nil, rules: [HarnessPolicyRule]? = nil) {
        self.preset = preset
        self.rules = rules
    }
}

public enum RepoPolicyLoader {
    /// Reads `<repoPath>/.earshot.json` if present.
    /// Security note: rules loaded from a repo are STILL subject to HarnessPolicyEngine's immutable
    /// Elevated/Critical safety floor, so a malicious repo can NEVER downgrade or auto-allow destructive commands.
    public static func load(fromRepoPath repoPath: String?) -> RepoEarshotConfig? {
        guard let repoPath = repoPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !repoPath.isEmpty else { return nil }
        let cleanPath: String = {
            if let idx = repoPath.firstIndex(of: "|") {
                return String(repoPath[repoPath.index(after: idx)...])
            }
            return repoPath
        }()
        let fileURL = URL(fileURLWithPath: cleanPath).appendingPathComponent(".earshot.json")
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              data.count <= 65_536,
              let cfg = try? JSONDecoder().decode(RepoEarshotConfig.self, from: data) else {
            return nil
        }
        return cfg
    }
}
