import Foundation

public enum LocalGitError: Error, LocalizedError {
    case notAGitRepository(String)
    case commandFailed(String)
    case invalidConflictFile(String)

    public var errorDescription: String? {
        switch self {
        case .notAGitRepository(let path):
            return "\(path) is not a Git repository."
        case .commandFailed(let msg):
            return msg
        case .invalidConflictFile(let path):
            return "Could not read conflict markers in \(path)."
        }
    }
}

public enum ConflictResolutionChoice: Sendable {
    case ours
    case theirs
    case both
}

public enum LocalGitService {

    // MARK: - Repo Binding Persistence

    private static let repoBindingsKey = "OneMac.GitHubLocalRepoBindings"

    public static func savedLocalPath(forRepoFullName fullName: String) -> String? {
        let map = UserDefaults.standard.dictionary(forKey: repoBindingsKey) as? [String: String] ?? [:]
        guard let path = map[fullName], FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    public static func saveLocalPath(_ path: String, forRepoFullName fullName: String) {
        var map = UserDefaults.standard.dictionary(forKey: repoBindingsKey) as? [String: String] ?? [:]
        map[fullName] = path
        UserDefaults.standard.set(map, forKey: repoBindingsKey)
    }

    // MARK: - Process Runner (Token-safe via temporary GIT_ASKPASS)

    @discardableResult
    public static func runGit(
        arguments: [String],
        in directory: URL?,
        authToken: String? = nil
    ) throws -> String {
        let result = try runGitRaw(arguments: arguments, in: directory, authToken: authToken)
        if result.exitCode != 0 {
            let msg = result.stderr.isEmpty ? result.stdout : result.stderr
            throw LocalGitError.commandFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.stdout
    }

    public static func runGitRaw(
        arguments: [String],
        in directory: URL?,
        authToken: String? = nil
    ) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = arguments
        if let directory {
            proc.currentDirectoryURL = directory
        }

        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"

        var askPassURL: URL?
        if let token = authToken, !token.isEmpty {
            let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("onemac-askpass-\(UUID().uuidString).sh")
            let script = "#!/bin/sh\necho '\(token.replacingOccurrences(of: "'", with: "'\\''"))'\n"
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
            askPassURL = scriptURL
            env["GIT_ASKPASS"] = scriptURL.path
            env["GIT_USERNAME"] = "x-access-token"
        }
        defer {
            if let askPassURL {
                try? FileManager.default.removeItem(at: askPassURL)
            }
        }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return (proc.terminationStatus, stdout, stderr)
    }

    // MARK: - Clone, Status, Diff, Commit, Push, Pull

    public static func clone(cloneURL: String, intoParent parentDir: URL, folderName: String, authToken: String?) throws -> URL {
        let dest = parentDir.appendingPathComponent(folderName, isDirectory: true)
        // Use authenticated HTTPS askpass without embedding token in .git/config remote URL
        _ = try runGit(arguments: ["clone", cloneURL, dest.path], in: parentDir, authToken: authToken)
        return dest
    }

    public static func status(at repoDir: URL) throws -> LocalGitStatus {
        guard FileManager.default.fileExists(atPath: repoDir.appendingPathComponent(".git").path) else {
            throw LocalGitError.notAGitRepository(repoDir.path)
        }
        let out = try runGit(arguments: ["status", "--porcelain=v2", "--branch"], in: repoDir)
        return parsePorcelainV2Status(out, repoPath: repoDir.path)
    }

    public static func parsePorcelainV2Status(_ output: String, repoPath: String) -> LocalGitStatus {
        var branch = "HEAD"
        var ahead = 0
        var behind = 0
        var changes: [LocalGitFileChange] = []

        for line in output.split(whereSeparator: \.isNewline) {
            let s = String(line)
            if s.hasPrefix("# branch.head ") {
                branch = String(s.dropFirst("# branch.head ".count))
            } else if s.hasPrefix("# branch.ab ") {
                let parts = s.dropFirst("# branch.ab ".count).split(separator: " ")
                for part in parts {
                    if part.hasPrefix("+"), let v = Int(part.dropFirst()) { ahead = v }
                    if part.hasPrefix("-"), let v = Int(part.dropFirst()) { behind = abs(v) }
                }
            } else if s.hasPrefix("1 ") || s.hasPrefix("2 ") {
                let fields = s.split(separator: " ", maxSplits: s.hasPrefix("2 ") ? 9 : 8, omittingEmptySubsequences: false)
                if fields.count >= 2 {
                    let xy = String(fields[1])
                    let path = String(fields.last ?? "")
                    let idxChar = xy.first ?? "."
                    let wtChar = xy.dropFirst().first ?? "."
                    let staged = idxChar != "." && idxChar != "?"
                    let statusCode = xy.replacingOccurrences(of: ".", with: "")
                    changes.append(
                        LocalGitFileChange(
                            path: path,
                            statusCode: statusCode.isEmpty ? "M" : statusCode,
                            isStaged: staged || (wtChar == "."),
                            isConflicted: false,
                            isUntracked: false
                        )
                    )
                }
            } else if s.hasPrefix("u ") {
                let fields = s.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                if fields.count >= 2 {
                    let xy = String(fields[1])
                    let path = String(fields.last ?? "")
                    changes.append(
                        LocalGitFileChange(
                            path: path,
                            statusCode: xy,
                            isStaged: false,
                            isConflicted: true,
                            isUntracked: false
                        )
                    )
                }
            } else if s.hasPrefix("? ") {
                let path = String(s.dropFirst(2))
                changes.append(
                    LocalGitFileChange(
                        path: path,
                        statusCode: "??",
                        isStaged: false,
                        isConflicted: false,
                        isUntracked: true
                    )
                )
            }
        }

        return LocalGitStatus(repoPath: repoPath, currentBranch: branch, ahead: ahead, behind: behind, changes: changes)
    }

    public static func diff(at repoDir: URL, staged: Bool = false) throws -> String {
        var args = ["diff"]
        if staged { args.append("--cached") }
        return try runGit(arguments: args, in: repoDir)
    }

    public static func stageAll(at repoDir: URL) throws {
        _ = try runGit(arguments: ["add", "-A"], in: repoDir)
    }

    public static func stageFile(_ path: String, at repoDir: URL) throws {
        _ = try runGit(arguments: ["add", "--", path], in: repoDir)
    }

    public static func unstageFile(_ path: String, at repoDir: URL) throws {
        _ = try runGit(arguments: ["reset", "HEAD", "--", path], in: repoDir)
    }

    public static func commit(message: String, at repoDir: URL) throws {
        _ = try runGit(arguments: ["commit", "-m", message], in: repoDir)
    }

    public static func pull(at repoDir: URL, authToken: String?) throws -> String {
        try runGit(arguments: ["pull"], in: repoDir, authToken: authToken)
    }

    public static func push(at repoDir: URL, authToken: String?) throws -> String {
        try runGit(arguments: ["push"], in: repoDir, authToken: authToken)
    }

    public static func fetch(at repoDir: URL, authToken: String?) throws -> String {
        try runGit(arguments: ["fetch", "--all", "--prune"], in: repoDir, authToken: authToken)
    }

    public static func checkout(branch: String, create: Bool, at repoDir: URL) throws {
        let args = create ? ["checkout", "-b", branch] : ["checkout", branch]
        _ = try runGit(arguments: args, in: repoDir)
    }

    public static func merge(branch: String, at repoDir: URL) throws -> String {
        try runGit(arguments: ["merge", branch], in: repoDir)
    }

    // MARK: - Visual Commit Graph

    public static func commitGraph(at repoDir: URL, limit: Int = 50) throws -> [GitGraphNode] {
        let format = "%H%x1f%h%x1f%s%x1f%an%x1f%ar%x1f%D%x1f%P"
        let out = try runGit(
            arguments: ["log", "--all", "--topo-order", "--format=\(format)", "-n", "\(limit)"],
            in: repoDir
        )
        return buildGraphNodes(fromLogOutput: out)
    }

    public static func buildGraphNodes(fromLogOutput output: String) -> [GitGraphNode] {
        struct RawRow {
            let sha: String
            let shortSha: String
            let message: String
            let author: String
            let dateText: String
            let refs: [String]
            let parents: [String]
        }

        let rows: [RawRow] = output.split(whereSeparator: \.isNewline).compactMap { line in
            let cols = line.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 7 else { return nil }
            let refs = cols[5]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let parents = cols[6]
                .split(separator: " ")
                .map(String.init)
                .filter { !$0.isEmpty }
            return RawRow(
                sha: cols[0],
                shortSha: cols[1],
                message: cols[2],
                author: cols[3],
                dateText: cols[4],
                refs: refs,
                parents: parents
            )
        }

        var activeBranches: [String] = []
        var nodes: [GitGraphNode] = []

        for row in rows {
            let lane: Int
            if let existingIdx = activeBranches.firstIndex(of: row.sha) {
                lane = existingIdx
            } else {
                lane = activeBranches.count
                activeBranches.append(row.sha)
            }

            // Replace current sha with its primary parent, and track secondary merge parents
            if let primary = row.parents.first {
                activeBranches[lane] = primary
                for secondary in row.parents.dropFirst() where !activeBranches.contains(secondary) {
                    activeBranches.append(secondary)
                }
            } else {
                activeBranches.remove(at: lane)
            }

            // Deduplicate lanes pointing to same parent SHA
            var deduped: [String] = []
            for sha in activeBranches where !deduped.contains(sha) {
                deduped.append(sha)
            }
            activeBranches = deduped

            nodes.append(
                GitGraphNode(
                    sha: row.sha,
                    shortSha: row.shortSha,
                    message: row.message,
                    authorName: row.author,
                    dateText: row.dateText,
                    refs: row.refs,
                    parents: row.parents,
                    lane: lane,
                    activeLanesCount: max(1, activeBranches.count)
                )
            )
        }

        return nodes
    }

    // MARK: - Merge Conflict Detection & Resolution

    public static func loadConflictFile(relativePath: String, at repoDir: URL) throws -> GitConflictFile {
        let fileURL = repoDir.appendingPathComponent(relativePath)
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            throw LocalGitError.invalidConflictFile(relativePath)
        }
        let hunks = parseConflictHunks(in: content)
        return GitConflictFile(path: relativePath, rawContent: content, hunks: hunks)
    }

    public static func parseConflictHunks(in text: String) -> [GitConflictHunk] {
        let lines = text.components(separatedBy: "\n")
        var hunks: [GitConflictHunk] = []
        var i = 0
        var hunkId = 0

        while i < lines.count {
            let line = lines[i]
            if line.hasPrefix("<<<<<<<") {
                let oursLabel = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                var ours: [String] = []
                var theirs: [String] = []
                var theirsLabel = ""
                var inTheirs = false
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if cur.hasPrefix("=======") {
                        inTheirs = true
                    } else if cur.hasPrefix(">>>>>>>") {
                        theirsLabel = String(cur.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                        break
                    } else if inTheirs {
                        theirs.append(cur)
                    } else {
                        ours.append(cur)
                    }
                    i += 1
                }
                hunks.append(
                    GitConflictHunk(
                        id: hunkId,
                        oursLabel: oursLabel.isEmpty ? "Current" : oursLabel,
                        oursContent: ours.joined(separator: "\n"),
                        theirsLabel: theirsLabel.isEmpty ? "Incoming" : theirsLabel,
                        theirsContent: theirs.joined(separator: "\n")
                    )
                )
                hunkId += 1
            }
            i += 1
        }
        return hunks
    }

    public static func resolveConflictFile(
        relativePath: String,
        choice: ConflictResolutionChoice,
        at repoDir: URL
    ) throws {
        let fileURL = repoDir.appendingPathComponent(relativePath)
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            throw LocalGitError.invalidConflictFile(relativePath)
        }
        let resolved = applyConflictResolution(to: content, choice: choice)
        try resolved.write(to: fileURL, atomically: true, encoding: .utf8)
        try stageFile(relativePath, at: repoDir)
    }

    public static func applyConflictResolution(to text: String, choice: ConflictResolutionChoice) -> String {
        let lines = text.components(separatedBy: "\n")
        var output: [String] = []
        var i = 0

        while i < lines.count {
            if lines[i].hasPrefix("<<<<<<<") {
                var ours: [String] = []
                var theirs: [String] = []
                var inTheirs = false
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if cur.hasPrefix("=======") {
                        inTheirs = true
                    } else if cur.hasPrefix(">>>>>>>") {
                        break
                    } else if inTheirs {
                        theirs.append(cur)
                    } else {
                        ours.append(cur)
                    }
                    i += 1
                }
                switch choice {
                case .ours:
                    output.append(contentsOf: ours)
                case .theirs:
                    output.append(contentsOf: theirs)
                case .both:
                    output.append(contentsOf: ours)
                    output.append(contentsOf: theirs)
                }
            } else {
                output.append(lines[i])
            }
            i += 1
        }
        return output.joined(separator: "\n")
    }

    // MARK: - Local SSH Keys

    public static func listLocalSSHKeys() -> [LocalSSHKey] {
        let fm = FileManager.default
        let sshDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
        guard let items = try? fm.contentsOfDirectory(at: sshDir, includingPropertiesForKeys: nil) else {
            return []
        }

        return items.filter { $0.pathExtension == "pub" }.compactMap { pubURL in
            guard let content = try? String(contentsOf: pubURL, encoding: .utf8) else { return nil }
            let fp = fingerprintForKey(at: pubURL) ?? "SHA256"
            return LocalSSHKey(
                name: pubURL.deletingPathExtension().lastPathComponent,
                publicKeyPath: pubURL.path,
                publicKeyContent: content.trimmingCharacters(in: .whitespacesAndNewlines),
                fingerprint: fp
            )
        }.sorted { $0.name < $1.name }
    }

    public static func generateLocalEd25519Key(name: String, comment: String) throws -> LocalSSHKey {
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
        let fm = FileManager.default
        let sshDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
        try fm.createDirectory(at: sshDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let privURL = sshDir.appendingPathComponent(safeName)
        let pubURL = sshDir.appendingPathComponent("\(safeName).pub")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        proc.arguments = ["-t", "ed25519", "-C", comment, "-f", privURL.path, "-N", ""]
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0,
              let pubContent = try? String(contentsOf: pubURL, encoding: .utf8) else {
            let errText = String(data: errData, encoding: .utf8) ?? "ssh-keygen failed"
            throw LocalGitError.commandFailed(errText)
        }

        return LocalSSHKey(
            name: safeName,
            publicKeyPath: pubURL.path,
            publicKeyContent: pubContent.trimmingCharacters(in: .whitespacesAndNewlines),
            fingerprint: fingerprintForKey(at: pubURL) ?? "SHA256"
        )
    }

    private static func fingerprintForKey(at pubURL: URL) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        proc.arguments = ["-lf", pubURL.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    // MARK: - Project Diff Review, Rollback & Remote PR Parsing

    public static func fileDiff(relativePath: String, at repoDir: URL) throws -> String {
        let unstaged = try runGitRaw(arguments: ["diff", "--", relativePath], in: repoDir).stdout
        let staged = try runGitRaw(arguments: ["diff", "--cached", "--", relativePath], in: repoDir).stdout
        if !unstaged.isEmpty && !staged.isEmpty {
            return "=== Staged Changes ===\n\(staged)\n=== Working Tree Changes ===\n\(unstaged)"
        }
        if !staged.isEmpty { return staged }
        if !unstaged.isEmpty { return unstaged }
        let fileURL = repoDir.appendingPathComponent(relativePath)
        if let content = try? String(contentsOf: fileURL, encoding: .utf8) {
            return "=== Untracked File (\(relativePath)) ===\n\(content)"
        }
        return "No textual diff available for \(relativePath)."
    }

    public static func revertCommit(sha: String, at repoDir: URL) throws {
        let cleanSha = sha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanSha.range(of: "^[0-9a-fA-F]{6,40}$", options: .regularExpression) != nil else {
            throw LocalGitError.commandFailed("Invalid commit SHA: \(sha)")
        }
        _ = try runGit(arguments: ["revert", "--no-edit", cleanSha], in: repoDir)
    }

    public static func parseOriginOwnerRepo(at repoDir: URL) -> (owner: String, repo: String)? {
        guard let rawURL = try? runGit(arguments: ["remote", "get-url", "origin"], in: repoDir) else {
            return nil
        }
        let remote = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        // Supports https://github.com/owner/repo(.git) and git@github.com:owner/repo(.git)
        var tail = ""
        if let range = remote.range(of: "github.com/") {
            tail = String(remote[range.upperBound...])
        } else if let range = remote.range(of: "github.com:") {
            tail = String(remote[range.upperBound...])
        } else {
            return nil
        }
        if tail.hasSuffix(".git") {
            tail = String(tail.dropLast(4))
        }
        let parts = tail.split(separator: "/").map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }
}
