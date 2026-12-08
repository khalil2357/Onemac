import Foundation
import AppKit
import SQLite3

public struct GeminiGlobalSnapshot: Sendable {
    public let registeredPathsLower: Set<String>
    public let sessionsByWorkspaceLower: [String: [GeminiSessionSummary]]
    public let allRecentSessions: [GeminiSessionSummary]
    public let totalSessionCount: Int
    public let totalBrainCount: Int
    public let antigravityRootPath: String

    public init(
        registeredPathsLower: Set<String>,
        sessionsByWorkspaceLower: [String: [GeminiSessionSummary]],
        allRecentSessions: [GeminiSessionSummary],
        totalSessionCount: Int,
        totalBrainCount: Int,
        antigravityRootPath: String
    ) {
        self.registeredPathsLower = registeredPathsLower
        self.sessionsByWorkspaceLower = sessionsByWorkspaceLower
        self.allRecentSessions = allRecentSessions
        self.totalSessionCount = totalSessionCount
        self.totalBrainCount = totalBrainCount
        self.antigravityRootPath = antigravityRootPath
    }
}

public enum GeminiIntegrationService {
    public static var defaultGeminiRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini", isDirectory: true)
    }

    public static var defaultGeminiAppURL: URL {
        URL(fileURLWithPath: "/Applications/Gemini.app")
    }

    public static var defaultAgyExecutableURL: URL {
        URL(fileURLWithPath: "/Applications/Gemini.app/Contents/Helpers/agy")
    }

    public static var defaultWorkspaceIndexURL: URL {
        ProjectManagerService.appSupportRoot.appendingPathComponent("gemini-workspace-index.json")
    }

    public static func antigravityRoot(geminiRoot: URL = defaultGeminiRoot) -> URL {
        geminiRoot.appendingPathComponent("antigravity", isDirectory: true)
    }

    public static func isGeminiAppInstalled(appURL: URL = defaultGeminiAppURL) -> Bool {
        FileManager.default.fileExists(atPath: appURL.path)
    }

    public static func resolveAgyExecutable(fallbackURL: URL = defaultAgyExecutableURL) -> String? {
        if FileManager.default.isExecutableFile(atPath: fallbackURL.path) {
            return fallbackURL.path
        }
        return RuntimeEnvironmentService.resolveExecutable("agy")
    }

    /// Reads the shared global ~/.gemini/antigravity metadata once for all projects (zero LLM calls, zero token cost).
    public static func loadGlobalSnapshot(geminiRoot: URL = defaultGeminiRoot) -> GeminiGlobalSnapshot {
        let fm = FileManager.default
        let agyRoot = antigravityRoot(geminiRoot: geminiRoot)
        let projectsFile = geminiRoot.appendingPathComponent("projects.json")

        var registeredPathsLower = Set<String>()
        if let data = try? Data(contentsOf: projectsFile),
           let rootObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let map = rootObj["projects"] as? [String: String] {
            for key in map.keys {
                let norm = normalizedPathKey(key)
                registeredPathsLower.insert(norm)
            }
        }

        let brainDir = agyRoot.appendingPathComponent("brain", isDirectory: true)
        let brainEntries = (try? fm.contentsOfDirectory(atPath: brainDir.path)) ?? []
        let brainCount = brainEntries.filter { !$0.hasPrefix(".") }.count

        let dbURL = agyRoot.appendingPathComponent("conversation_summaries.db")
        let (totalSessions, byWorkspace, recent) = queryConversationSummaries(at: dbURL)

        return GeminiGlobalSnapshot(
            registeredPathsLower: registeredPathsLower,
            sessionsByWorkspaceLower: byWorkspace,
            allRecentSessions: recent,
            totalSessionCount: totalSessions,
            totalBrainCount: brainCount,
            antigravityRootPath: agyRoot.path
        )
    }

    public static func status(
        for projectURL: URL,
        using snapshot: GeminiGlobalSnapshot,
        geminiAppURL: URL = defaultGeminiAppURL
    ) -> GeminiProjectStatus {
        let key = normalizedPathKey(projectURL.path)
        let projectSessions = snapshot.sessionsByWorkspaceLower[key] ?? []
        return GeminiProjectStatus(
            isGeminiAppInstalled: isGeminiAppInstalled(appURL: geminiAppURL),
            isAgyInstalled: resolveAgyExecutable() != nil,
            isRegisteredGlobally: snapshot.registeredPathsLower.contains(key) || !projectSessions.isEmpty,
            projectSessions: projectSessions,
            globalSessionCount: snapshot.totalSessionCount,
            globalBrainCount: snapshot.totalBrainCount,
            globalStorageRoot: snapshot.antigravityRootPath
        )
    }

    public static func registerProjectGlobally(
        _ project: ManagedProject,
        geminiRoot: URL = defaultGeminiRoot,
        indexURL: URL = defaultWorkspaceIndexURL
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: geminiRoot, withIntermediateDirectories: true)

        // 1. Register workspace folder in ~/.gemini/projects.json without altering existing keys
        let projectsFile = geminiRoot.appendingPathComponent("projects.json")
        var projectsMap: [String: String] = [:]
        if let data = try? Data(contentsOf: projectsFile),
           let rootObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let existing = rootObj["projects"] as? [String: String] {
            projectsMap = existing
        }

        let targetNorm = normalizedPathKey(project.rootURL.path)
        let alreadyMapped = projectsMap.keys.contains { normalizedPathKey($0) == targetNorm }
        if !alreadyMapped {
            let baseSlug = normalizedSlug(from: project.name)
            var slug = baseSlug
            var suffix = 1
            let usedSlugs = Set(projectsMap.values)
            while usedSlugs.contains(slug) {
                slug = "\(baseSlug)-\(suffix)"
                suffix += 1
            }
            projectsMap[project.rootURL.path] = slug
            let payload: [String: Any] = ["projects": projectsMap]
            let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try jsonData.write(to: projectsFile, options: .atomic)
        }

        // 2. Store ultra-compact workspace index metadata (few bytes; global brain stays shared in ~/.gemini/antigravity)
        try fm.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var indexRoot: [String: [String: String]] = [:]
        if let existingIndex = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: existingIndex) {
            indexRoot = decoded
        }
        var entry: [String: String] = [
            "name": project.name,
            "path": project.rootURL.path,
            "framework": project.framework.displayName,
            "globalBrain": antigravityRoot(geminiRoot: geminiRoot).path
        ]
        if let be = project.backend {
            entry["backend"] = "\(be.framework.displayName):\(be.relativePath):\(be.detectedPort ?? be.preferredPort)"
        }
        if let fe = project.frontend {
            entry["frontend"] = "\(fe.framework.displayName):\(fe.relativePath):\(fe.detectedPort ?? fe.preferredPort)"
        }
        if let db = project.databaseLink {
            entry["database"] = "\(db.engine.rawValue):\(db.databaseName)"
        }
        indexRoot[targetNorm] = entry
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let outData = try encoder.encode(indexRoot)
        try outData.write(to: indexURL, options: .atomic)
    }

    public static func connectAndOpenGeminiApp(
        for project: ManagedProject,
        geminiRoot: URL = defaultGeminiRoot,
        geminiAppURL: URL = defaultGeminiAppURL,
        indexURL: URL = defaultWorkspaceIndexURL
    ) throws -> GeminiProjectStatus {
        guard isGeminiAppInstalled(appURL: geminiAppURL) else {
            throw ProjectError.missingRuntime("Gemini.app (/Applications/Gemini.app)")
        }
        try registerProjectGlobally(project, geminiRoot: geminiRoot, indexURL: indexURL)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", geminiAppURL.path]
        proc.standardInput = FileHandle.nullDevice
        try proc.run()

        let snapshot = loadGlobalSnapshot(geminiRoot: geminiRoot)
        return status(for: project.rootURL, using: snapshot, geminiAppURL: geminiAppURL)
    }

    public static func openAntigravityApp(
        for project: ManagedProject,
        geminiRoot: URL = defaultGeminiRoot,
        geminiAppURL: URL = defaultGeminiAppURL,
        indexURL: URL = defaultWorkspaceIndexURL
    ) throws {
        try registerProjectGlobally(project, geminiRoot: geminiRoot, indexURL: indexURL)
        let standaloneURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
        if FileManager.default.fileExists(atPath: standaloneURL.path) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", standaloneURL.path, project.rootURL.path]
            proc.standardInput = FileHandle.nullDevice
            try proc.run()
            return
        }
        if resolveAgyExecutable() != nil {
            let matchingSession = loadGlobalSnapshot(geminiRoot: geminiRoot)
                .sessionsByWorkspaceLower[normalizedPathKey(project.rootURL.path)]?.first?.id
            try openWorkspaceInAntigravityCLI(project: project, sessionId: matchingSession, geminiRoot: geminiRoot)
            return
        }
        guard isGeminiAppInstalled(appURL: geminiAppURL) else {
            throw ProjectError.missingRuntime("Antigravity (/Applications/Gemini.app)")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", geminiAppURL.path]
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
    }

    /// Launches Gemini Antigravity CLI (`agy`) in Terminal with the project attached & previous global session resumed.
    public static func openWorkspaceInAntigravityCLI(
        project: ManagedProject,
        sessionId: String? = nil,
        geminiRoot: URL = defaultGeminiRoot
    ) throws {
        guard let agyBin = resolveAgyExecutable() else {
            throw ProjectError.missingRuntime("Antigravity CLI (agy)")
        }
        try registerProjectGlobally(project, geminiRoot: geminiRoot)

        let resumeFlag: String
        if let sessionId, !sessionId.isEmpty {
            let safeId = sessionId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            resumeFlag = "--conversation \(safeId)"
        } else {
            resumeFlag = "--continue"
        }

        let escapedDir = project.rootURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let escapedBin = agyBin.replacingOccurrences(of: "'", with: "'\\''")
        let scriptCommand = "cd '\(escapedDir)' && '\(escapedBin)' --add-dir '\(escapedDir)' \(resumeFlag)"
        let appleScript = """
        tell application "Terminal"
            activate
            do script "\(scriptCommand.replacingOccurrences(of: "\"", with: "\\\""))"
        end tell
        """
        let res = RuntimeEnvironmentService.runCommand(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", appleScript],
            timeoutSeconds: 8
        )
        if res.exitCode != 0 {
            throw ProjectError.commandFailed(res.stderr.isEmpty ? "Failed to open Terminal for Antigravity CLI." : res.stderr)
        }
    }

    // MARK: - Helpers

    public static func normalizedPathKey(_ rawPath: String) -> String {
        URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    }

    private static func normalizedSlug(from name: String) -> String {
        let lower = name.lowercased()
        let mapped = lower.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped).split(separator: "-").joined(separator: "-")
        return collapsed.isEmpty ? "project" : collapsed
    }

    private static func queryConversationSummaries(
        at dbURL: URL
    ) -> (total: Int, byWorkspace: [String: [GeminiSessionSummary]], recent: [GeminiSessionSummary]) {
        guard FileManager.default.isReadableFile(atPath: dbURL.path) else {
            return (0, [:], [])
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let handle = db else {
            if db != nil { sqlite3_close(db) }
            return (0, [:], [])
        }
        defer { sqlite3_close(handle) }

        var totalCount = 0
        var countStmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM conversation_summaries", -1, &countStmt, nil) == SQLITE_OK {
            if sqlite3_step(countStmt) == SQLITE_ROW {
                totalCount = Int(sqlite3_column_int(countStmt, 0))
            }
        }
        if countStmt != nil { sqlite3_finalize(countStmt) }

        var byWorkspace: [String: [GeminiSessionSummary]] = [:]
        var recent: [GeminiSessionSummary] = []

        let sql = """
        SELECT conversation_id, title, workspace_uris, last_modified_time
        FROM conversation_summaries
        ORDER BY last_modified_time DESC
        LIMIT 250
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            return (totalCount, byWorkspace, recent)
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = columnText(stmt, 0)
            let rawTitle = columnText(stmt, 1)
            let title = rawTitle.isEmpty ? "Session \(String(id.prefix(8)))" : rawTitle
            let urisRaw = columnText(stmt, 2)
            let modified = columnText(stmt, 3)

            let parsedURIs = parseWorkspaceURIs(urisRaw)
            let firstPath = parsedURIs.first ?? ""
            let item = GeminiSessionSummary(id: id, title: title, workspacePath: firstPath, lastModifiedAt: modified)
            if recent.count < 8 {
                recent.append(item)
            }
            for path in parsedURIs {
                let key = normalizedPathKey(path)
                if (byWorkspace[key]?.count ?? 0) < 6 {
                    byWorkspace[key, default: []].append(item)
                }
            }
        }

        return (totalCount, byWorkspace, recent)
    }

    private static func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private static func parseWorkspaceURIs(_ raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return arr.compactMap { uriString in
            if uriString.hasPrefix("file://"), let url = URL(string: uriString) {
                return url.path
            }
            return uriString.hasPrefix("/") ? uriString : nil
        }
    }
}
