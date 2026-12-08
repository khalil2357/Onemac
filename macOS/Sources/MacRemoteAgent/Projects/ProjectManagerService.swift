import Foundation
import AppKit

public enum ProjectManagerService {

    public static var defaultProjectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects", isDirectory: true)
    }

    public static var appSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("OneMac", isDirectory: true)
    }

    public static var defaultTemplatesFile: URL {
        appSupportRoot.appendingPathComponent("project-templates.json")
    }

    public static var defaultBackupsDirectory: URL {
        appSupportRoot.appendingPathComponent("Backups", isDirectory: true)
    }

    // MARK: - Path & Name Validation

    public static func validateProjectName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else {
            throw ProjectError.invalidProjectName(raw)
        }
        guard !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains(".."), !trimmed.hasPrefix(".") else {
            throw ProjectError.invalidProjectName(raw)
        }
        let regex = "^[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}$"
        guard trimmed.range(of: regex, options: .regularExpression) != nil else {
            throw ProjectError.invalidProjectName(raw)
        }
        return trimmed
    }

    /// Resolves symlinks cleanly even when deep target subpaths do not yet exist on disk.
    public static func resolveCanonicalURL(_ url: URL) -> URL {
        let fm = FileManager.default
        let standardized = url.standardizedFileURL
        var trailing: [String] = []
        var cursor = standardized

        while cursor.path != "/" && !fm.fileExists(atPath: cursor.path) {
            trailing.append(cursor.lastPathComponent)
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }

        var resolved = cursor.resolvingSymlinksInPath().standardizedFileURL
        for component in trailing.reversed() where !component.isEmpty && component != "." {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL
    }

    public static func validatePathInsideProjects(_ candidate: URL, baseRoot: URL = defaultProjectsRoot) throws -> URL {
        let resolvedBase = resolveCanonicalURL(baseRoot)
        let resolvedCandidate = resolveCanonicalURL(candidate)

        let baseComps = resolvedBase.pathComponents
        let candComps = resolvedCandidate.pathComponents
        guard candComps.count >= baseComps.count else {
            throw ProjectError.outsideProjectsDirectory(candidate.path)
        }

        let isCaseSensitive = (try? resolvedBase.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false

        for idx in 0..<baseComps.count {
            let lhs = candComps[idx]
            let rhs = baseComps[idx]
            let equal = isCaseSensitive ? (lhs == rhs) : (lhs.caseInsensitiveCompare(rhs) == .orderedSame)
            if !equal {
                throw ProjectError.outsideProjectsDirectory(candidate.path)
            }
        }
        return resolvedCandidate
    }

    public static func ensureProjectsRootExists(at root: URL = defaultProjectsRoot) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public static func componentKey(projectId: String, role: ProjectServiceRole) -> String {
        "\(projectId)::\(role.rawValue)"
    }

    // MARK: - Project Discovery

    public static func discoverProjects(
        in rootURL: URL = defaultProjectsRoot,
        activePorts: [PortEntry]? = nil,
        startedComponents: [String: (pid: Int32, port: Int?)] = [:],
        startedProcesses: [String: (pid: Int32, port: Int?)] = [:],
        geminiSnapshot: GeminiGlobalSnapshot? = nil
    ) -> [ManagedProject] {
        try? ensureProjectsRootExists(at: rootURL)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let ports = activePorts ?? PortManagerService.listPorts(includeAllStates: false)
        let candidatePids = Array(Set(ports.filter { !$0.isSystemProtected && !$0.isSelfProcess }.map(\.pid)))
        let pidCwds = resolveProcessWorkingDirectories(pids: candidatePids)
        let gemSnap = geminiSnapshot ?? GeminiIntegrationService.loadGlobalSnapshot()

        var results: [ManagedProject] = []
        for dir in entries.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            let name = dir.lastPathComponent
            if ignoredRootNames.contains(name.lowercased()) || name.hasPrefix(".") { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }

            var project = inspectProjectDirectory(rootURL: dir, geminiSnapshot: gemSnap)

            // Reconcile running states independently per Backend and Frontend component
            if var be = project.backend {
                be = reconcileComponentRuntime(
                    be,
                    projectId: project.id,
                    ports: ports,
                    pidCwds: pidCwds,
                    startedComponents: startedComponents,
                    legacyStarted: startedProcesses[project.id]
                )
                project.backend = be
            }

            if var fe = project.frontend {
                fe = reconcileComponentRuntime(
                    fe,
                    projectId: project.id,
                    ports: ports,
                    pidCwds: pidCwds,
                    startedComponents: startedComponents,
                    legacyStarted: (project.backend == nil) ? startedProcesses[project.id] : nil
                )
                project.frontend = fe
            }

            project = synchronizeProjectAggregateState(project)
            results.append(project)
        }
        return results
    }

    private static let ignoredRootNames: Set<String> = [
        "node_modules", "vendor", ".git", ".next", "dist", "build", "backups", "logs"
    ]

    private static let ignoredSubfolderNames: Set<String> = [
        "node_modules", "vendor", ".git", ".next", "dist", "build", "backups", "logs",
        "docs", "documentation", "nginx", "postman", "scripts", "tools", "assets",
        "db", "db-dumps", "database", "migrations", "prisma", "postgres-init",
        "uploads", "storage", "resources", "config", "test", "tests", "e2e", "coverage",
        "observability", "reports", "packages", "examples", "scratch", "public"
    ]

    private static func reconcileComponentRuntime(
        _ component: ProjectServiceComponent,
        projectId: String,
        ports: [PortEntry],
        pidCwds: [Int32: String],
        startedComponents: [String: (pid: Int32, port: Int?)],
        legacyStarted: (pid: Int32, port: Int?)?
    ) -> ProjectServiceComponent {
        var updated = component
        let key = componentKey(projectId: projectId, role: component.role)

        if let tracked = startedComponents[key] ?? legacyStarted {
            updated.runState = .running
            updated.pid = tracked.pid
            updated.startedByOneMac = true
            let livePort = ports.first(where: { $0.pid == tracked.pid && $0.portProtocol == "TCP" && $0.state == "LISTEN" })?.port
                ?? tracked.port
                ?? component.preferredPort
            updated.detectedPort = livePort
            updated.liveURL = URL(string: "http://127.0.0.1:\(livePort)")
            return updated
        }

        let compPath = resolveCanonicalURL(component.directoryURL).path
        let isCaseSensitive = (try? component.directoryURL.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false

        if let matchedPort = ports.first(where: { entry in
            guard entry.portProtocol == "TCP", entry.state == "LISTEN", let cwd = pidCwds[entry.pid] else { return false }
            if isCaseSensitive {
                return cwd == compPath || cwd.hasPrefix(compPath + "/")
            } else {
                let cLower = cwd.lowercased()
                let pLower = compPath.lowercased()
                return cLower == pLower || cLower.hasPrefix(pLower + "/")
            }
        }) {
            updated.runState = .running
            updated.pid = matchedPort.pid
            updated.startedByOneMac = false
            updated.detectedPort = matchedPort.port
            updated.liveURL = URL(string: "http://127.0.0.1:\(matchedPort.port)")
        }
        return updated
    }

    public static func synchronizeProjectAggregateState(_ project: ManagedProject) -> ManagedProject {
        var copy = project
        let comps = copy.components
        if comps.isEmpty {
            return copy
        }

        if let fe = copy.frontend, fe.runState == .running {
            copy.liveURL = fe.liveURL
            copy.detectedPort = fe.detectedPort
            copy.pid = fe.pid
            copy.startedByOneMac = fe.startedByOneMac
        } else if let be = copy.backend, be.runState == .running {
            copy.liveURL = be.liveURL
            copy.detectedPort = be.detectedPort
            copy.pid = be.pid
            copy.startedByOneMac = be.startedByOneMac
        } else {
            copy.liveURL = nil
            copy.detectedPort = nil
            copy.pid = nil
            copy.startedByOneMac = false
        }

        if comps.contains(where: { $0.runState == .error }) {
            copy.runState = .error
        } else if comps.contains(where: { $0.runState == .starting }) {
            copy.runState = .starting
        } else if let fe = copy.frontend, let be = copy.backend {
            if fe.runState == .running && be.runState == .running {
                copy.runState = .running
            } else if fe.runState == .running || be.runState == .running {
                // Backend or frontend running individually still marks project active
                copy.runState = .running
            } else {
                copy.runState = .stopped
            }
        } else if comps.allSatisfy({ $0.runState == .running }) {
            copy.runState = .running
        } else {
            copy.runState = .stopped
        }
        return copy
    }

    // MARK: - Smart Multi-Component Project Analysis

    private struct CandidateInspection {
        let url: URL
        let relativePath: String
        let framework: ProjectFramework
        let command: String
        let port: Int
        let hasExplicitPortConfig: Bool
        let entryPoint: String?
        let isRunnable: Bool
        let inferredRole: ProjectServiceRole
        let packageKeywords: Set<String>
        let envEntries: [ProjectEnvEntry]
        let hasOwnEnvFile: Bool
        let isWrapperOnly: Bool
    }

    public static func inspectProjectDirectory(
        rootURL dir: URL,
        geminiSnapshot: GeminiGlobalSnapshot? = nil
    ) -> ManagedProject {
        let fm = FileManager.default
        let name = dir.lastPathComponent

        let rootInspection = analyzeSingleDirectory(rootURL: dir, targetURL: dir)
        let rootEnvMap = buildEnvMap(from: rootInspection.envEntries)

        var candidateDirs: [URL] = []
        if let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
                let childName = child.lastPathComponent.lowercased()
                if ignoredSubfolderNames.contains(childName) || childName.hasPrefix(".") { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
                candidateDirs.append(child)

                // Check 1 nested level under container folders like `app/` or `ui/` if needed
                if ["ui", "apps", "app", "frontend", "web"].contains(childName),
                   let grandChildren = try? fm.contentsOfDirectory(
                       at: child,
                       includingPropertiesForKeys: [.isDirectoryKey],
                       options: [.skipsHiddenFiles]
                   ) {
                    for gc in grandChildren {
                        let gcLower = gc.lastPathComponent.lowercased()
                        if ignoredSubfolderNames.contains(gcLower) || gcLower.hasPrefix(".") { continue }
                        var gcIsDir: ObjCBool = false
                        if fm.fileExists(atPath: gc.path, isDirectory: &gcIsDir), gcIsDir.boolValue {
                            candidateDirs.append(gc)
                        }
                    }
                }
            }
        }

        // Evaluate runnable subfolder candidates
        var analyzedSubs: [CandidateInspection] = []
        for subURL in candidateDirs {
            let subRel = relativeSubpath(from: dir, to: subURL)
            // Avoid adding nested child inside a runnable parent (e.g. skip ui/admin if ui already runs admin via prefix)
            if analyzedSubs.contains(where: { existing in
                existing.isRunnable && !existing.isWrapperOnly && subRel.hasPrefix(existing.relativePath + "/")
            }) {
                continue
            }
            let inspected = analyzeSingleDirectory(rootURL: dir, targetURL: subURL)
            if inspected.isRunnable && !inspected.isWrapperOnly {
                analyzedSubs.append(inspected)
            }
        }

        // Select best backend & frontend components cleanly within one unified project
        var selectedBackend: ProjectServiceComponent?
        var selectedFrontend: ProjectServiceComponent?

        let backendSub = pickBestComponent(from: analyzedSubs, role: .backend)
        let frontendSub = pickBestComponent(from: analyzedSubs, role: .frontend)

        if let be = backendSub {
            selectedBackend = buildServiceComponent(from: be, role: .backend, rootEnvMap: rootEnvMap)
        }
        if let fe = frontendSub, fe.url != backendSub?.url {
            selectedFrontend = buildServiceComponent(from: fe, role: .frontend, rootEnvMap: rootEnvMap)
        }

        // Fall back to root project inspection when subdirectories don't define separated frontend/backend services
        if selectedBackend == nil && selectedFrontend == nil && rootInspection.isRunnable {
            let role = rootInspection.inferredRole
            let comp = buildServiceComponent(from: rootInspection, role: role, rootEnvMap: rootEnvMap)
            if role == .backend {
                selectedBackend = comp
            } else {
                selectedFrontend = comp
            }
        } else if (selectedBackend != nil || selectedFrontend != nil), rootInspection.isRunnable && !rootInspection.isWrapperOnly {
            // Hybrid root + subfolder: e.g. root has backend API while `frontend/` exists, or vice-versa
            if selectedBackend == nil && rootInspection.inferredRole == .backend {
                selectedBackend = buildServiceComponent(from: rootInspection, role: .backend, rootEnvMap: rootEnvMap)
            } else if selectedFrontend == nil && rootInspection.inferredRole == .frontend {
                selectedFrontend = buildServiceComponent(from: rootInspection, role: .frontend, rootEnvMap: rootEnvMap)
            }
        }

        // Prevent identical default port collision between co-hosted backend and frontend (e.g. NestJS 3000 + Next.js 3000)
        if var be = selectedBackend, let fe = selectedFrontend, be.preferredPort == fe.preferredPort {
            let feEnvMap = buildEnvMap(from: (frontendSub ?? rootInspection).envEntries)
            let beEnvMap = buildEnvMap(from: (backendSub ?? rootInspection).envEntries)
            if let apiHintPort = extractAPIUrlPortHint(from: feEnvMap), apiHintPort != fe.preferredPort {
                be = ProjectServiceComponent(
                    role: .backend,
                    framework: be.framework,
                    directoryURL: be.directoryURL,
                    relativePath: be.relativePath,
                    entryPoint: be.entryPoint,
                    devCommand: applyPortToCommand(be.devCommand, framework: be.framework, port: apiHintPort),
                    preferredPort: apiHintPort,
                    detectedPort: be.detectedPort,
                    liveURL: be.liveURL,
                    runState: be.runState,
                    pid: be.pid,
                    startedByOneMac: be.startedByOneMac,
                    hasDependencies: be.hasDependencies,
                    hasEnvFile: be.hasEnvFile
                )
                selectedBackend = be
            } else if !backendSubHadExplicitPort(backendSub, envMap: beEnvMap) {
                let shiftedPort = (fe.preferredPort == 3000) ? 3001 : (fe.preferredPort + 1)
                selectedBackend = ProjectServiceComponent(
                    role: .backend,
                    framework: be.framework,
                    directoryURL: be.directoryURL,
                    relativePath: be.relativePath,
                    entryPoint: be.entryPoint,
                    devCommand: applyPortToCommand(be.devCommand, framework: be.framework, port: shiftedPort),
                    preferredPort: shiftedPort,
                    detectedPort: be.detectedPort,
                    liveURL: be.liveURL,
                    runState: be.runState,
                    pid: be.pid,
                    startedByOneMac: be.startedByOneMac,
                    hasDependencies: be.hasDependencies,
                    hasEnvFile: be.hasEnvFile
                )
            }
        }

        // Aggregate metadata
        let primaryComp = selectedFrontend ?? selectedBackend
        let primaryWorkingURL = primaryComp?.directoryURL ?? rootInspection.url
        let primaryFramework = primaryComp?.framework ?? rootInspection.framework
        let primaryCommand = primaryComp?.devCommand ?? rootInspection.command
        let primaryPort = primaryComp?.preferredPort ?? rootInspection.port
        let hasRunnable = (selectedBackend != nil || selectedFrontend != nil)

        // Merge .env across root, backend, and frontend for database discovery
        var mergedEnvMap = rootEnvMap
        if let be = selectedBackend {
            let beEnv = parseEnvHierarchy(in: be.directoryURL)
            for (k, v) in buildEnvMap(from: beEnv) {
                mergedEnvMap[k] = v
            }
        }
        if let fe = selectedFrontend {
            let feEnv = parseEnvHierarchy(in: fe.directoryURL)
            for (k, v) in buildEnvMap(from: feEnv) {
                mergedEnvMap[k] = v
            }
        }

        let dbLink = parseDatabaseLink(from: mergedEnvMap)
        let dbReqs = detectDatabaseRequirements(
            rootURL: dir,
            backendURL: selectedBackend?.directoryURL,
            frontendURL: selectedFrontend?.directoryURL,
            envMap: mergedEnvMap,
            dbLink: dbLink
        )

        let isGitRepo = fm.fileExists(atPath: dir.appendingPathComponent(".git").path)
        var gitBranch: String?
        if isGitRepo {
            let st = try? LocalGitService.status(at: dir)
            gitBranch = st?.currentBranch
        }

        let hasAnyEnv = (selectedBackend?.hasEnvFile ?? false)
            || (selectedFrontend?.hasEnvFile ?? false)
            || rootInspection.hasOwnEnvFile
        let allDepsPresent = (selectedBackend?.hasDependencies ?? true) && (selectedFrontend?.hasDependencies ?? true)

        let gemStatus = geminiSnapshot.map {
            GeminiIntegrationService.status(for: dir, using: $0)
        }

        return ManagedProject(
            id: name,
            name: name,
            rootURL: dir,
            workingURL: primaryWorkingURL,
            framework: primaryFramework,
            devCommand: primaryCommand,
            preferredPort: primaryPort,
            isGitRepo: isGitRepo,
            gitBranch: gitBranch,
            databaseLink: dbLink,
            databaseRequirements: dbReqs,
            hasEnvFile: hasAnyEnv,
            hasDependencies: allDepsPresent,
            backend: selectedBackend,
            frontend: selectedFrontend,
            hasRunnableServer: hasRunnable,
            geminiStatus: gemStatus
        )
    }

    private static func backendSubHadExplicitPort(_ sub: CandidateInspection?, envMap: [String: String]) -> Bool {
        if let sub, sub.hasExplicitPortConfig { return true }
        return ["PORT", "APP_PORT", "SERVER_PORT"].contains(where: { envMap[$0].flatMap(Int.init) != nil })
    }

    private static func pickBestComponent(from list: [CandidateInspection], role: ProjectServiceRole) -> CandidateInspection? {
        let matching = list.filter { $0.inferredRole == role }
        guard !matching.isEmpty else { return nil }
        return matching.sorted { a, b in
            let scoreA = componentSpecificityScore(a, role: role)
            let scoreB = componentSpecificityScore(b, role: role)
            return scoreA > scoreB
        }.first
    }

    private static func componentSpecificityScore(_ item: CandidateInspection, role: ProjectServiceRole) -> Int {
        let lower = item.relativePath.lowercased()
        var score = 0
        if role == .backend {
            if lower == "backend" || lower.hasSuffix("-backend") || lower.hasSuffix("_backend") { score += 50 }
            if lower == "api" || lower.hasSuffix("-api") || lower == "server" || lower.hasSuffix("-server") { score += 40 }
            if item.framework == .laravel || item.framework == .nestjs { score += 20 }
        } else {
            if lower == "frontend" || lower.hasSuffix("-frontend") || lower.hasSuffix("_frontend") { score += 50 }
            if lower == "web" || lower == "client" || lower == "ui" || lower.hasSuffix("-web") { score += 40 }
            if item.framework == .nextjs || item.framework == .react { score += 20 }
        }
        if !lower.contains("/") { score += 10 }
        return score
    }

    private static func buildServiceComponent(
        from inspection: CandidateInspection,
        role: ProjectServiceRole,
        rootEnvMap: [String: String]
    ) -> ProjectServiceComponent {
        let localEnvMap = buildEnvMap(from: inspection.envEntries)
        var merged = rootEnvMap
        for (k, v) in localEnvMap { merged[k] = v }

        let envPort = (
            merged["PORT"]
                ?? merged["APP_PORT"]
                ?? (role == .frontend ? (merged["NEXT_PUBLIC_APP_PORT"] ?? merged["VITE_PORT"]) : merged["SERVER_PORT"])
        ).flatMap(Int.init)

        let preferredPort = inspection.hasExplicitPortConfig
            ? inspection.port
            : (envPort ?? inspection.port)
        let cmd = applyPortToCommand(inspection.command, framework: inspection.framework, port: preferredPort)
        let hasDeps = checkDependenciesPresent(in: inspection.url, framework: inspection.framework)

        return ProjectServiceComponent(
            role: role,
            framework: inspection.framework,
            directoryURL: inspection.url,
            relativePath: inspection.relativePath,
            entryPoint: inspection.entryPoint,
            devCommand: cmd,
            preferredPort: preferredPort,
            hasDependencies: hasDeps,
            hasEnvFile: inspection.hasOwnEnvFile || !rootEnvMap.isEmpty
        )
    }

    private static func analyzeSingleDirectory(rootURL: URL, targetURL dir: URL) -> CandidateInspection {
        let fm = FileManager.default
        let rel = relativeSubpath(from: rootURL, to: dir)
        let lowerName = dir.lastPathComponent.lowercased()
        let envEntries = parseEnvHierarchy(in: dir)
        let hasEnv = fm.fileExists(atPath: dir.appendingPathComponent(".env").path)
            || fm.fileExists(atPath: dir.appendingPathComponent(".env.local").path)

        let nameHintBackend = lowerName == "backend" || lowerName == "api" || lowerName == "server"
            || lowerName.contains("backend") || lowerName.hasSuffix("-api") || lowerName.hasSuffix("_api")
            || lowerName.hasSuffix("-server") || lowerName.contains("gateway")
        let nameHintFrontend = lowerName == "frontend" || lowerName == "client" || lowerName == "web"
            || lowerName == "ui" || lowerName == "admin" || lowerName == "storefront"
            || lowerName.contains("frontend") || lowerName.hasSuffix("-web") || lowerName.hasSuffix("-client")
            || lowerName.hasSuffix("-ui") || lowerName == "e-com"

        // 1. Laravel
        if fm.fileExists(atPath: dir.appendingPathComponent("artisan").path) {
            return CandidateInspection(
                url: dir,
                relativePath: rel,
                framework: .laravel,
                command: "php artisan serve --host=127.0.0.1 --port=8000",
                port: 8000,
                hasExplicitPortConfig: false,
                entryPoint: "artisan",
                isRunnable: true,
                inferredRole: .backend,
                packageKeywords: ["laravel", "php"],
                envEntries: envEntries,
                hasOwnEnvFile: hasEnv,
                isWrapperOnly: false
            )
        }

        // 2. PHP
        if fm.fileExists(atPath: dir.appendingPathComponent("composer.json").path)
            || fm.fileExists(atPath: dir.appendingPathComponent("public/index.php").path)
            || fm.fileExists(atPath: dir.appendingPathComponent("index.php").path) {
            let hasPublicIndex = fm.fileExists(atPath: dir.appendingPathComponent("public/index.php").path)
            let docRoot = hasPublicIndex ? " -t public" : ""
            let entry = hasPublicIndex ? "public/index.php" : (fm.fileExists(atPath: dir.appendingPathComponent("index.php").path) ? "index.php" : "composer.json")
            return CandidateInspection(
                url: dir,
                relativePath: rel,
                framework: .php,
                command: "php -S 127.0.0.1:8080\(docRoot)",
                port: 8080,
                hasExplicitPortConfig: false,
                entryPoint: entry,
                isRunnable: true,
                inferredRole: nameHintFrontend ? .frontend : .backend,
                packageKeywords: ["php", "composer"],
                envEntries: envEntries,
                hasOwnEnvFile: hasEnv,
                isWrapperOnly: false
            )
        }

        // 3. Node.js / React / Next.js / NestJS
        let pkgURL = dir.appendingPathComponent("package.json")
        if fm.fileExists(atPath: pkgURL.path),
           let data = try? Data(contentsOf: pkgURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let deps = (json["dependencies"] as? [String: Any] ?? [:])
                .merging(json["devDependencies"] as? [String: Any] ?? [:], uniquingKeysWith: { a, _ in a })
            let scripts = json["scripts"] as? [String: String] ?? [:]

            let pm: String
            if fm.fileExists(atPath: dir.appendingPathComponent("pnpm-lock.yaml").path) {
                pm = "pnpm"
            } else if fm.fileExists(atPath: dir.appendingPathComponent("yarn.lock").path) {
                pm = "yarn"
            } else if fm.fileExists(atPath: dir.appendingPathComponent("bun.lockb").path) {
                pm = "bun"
            } else {
                pm = "npm"
            }

            let runPrefix = (pm == "npm") ? "npm run " : "\(pm) "
            let chosenScriptKey = ["dev", "start:dev", "start", "serve", "web"].first(where: { scripts[$0] != nil })
            let rawScriptBody = chosenScriptKey.flatMap { scripts[$0] } ?? ""
            let scriptPort = extractPortFromScript(rawScriptBody)
            let keywords = Set(deps.keys.map { $0.lowercased() })

            // Workspace wrapper detection (e.g., pnpm/npm monorepo root running `concurrently` across backend+frontend filters)
            let isMonorepoWrapper = rel == "." && (
                (json["workspaces"] != nil && deps["next"] == nil && deps["vite"] == nil && deps["@nestjs/core"] == nil && deps["express"] == nil)
                || rawScriptBody.contains("concurrently")
                || (scripts.isEmpty && (fm.fileExists(atPath: dir.appendingPathComponent("pnpm-workspace.yaml").path) || deps.isEmpty))
            )

            // Ignore empty marker `package.json` without scripts/deps/entry points
            let hasEntryJS = fm.fileExists(atPath: dir.appendingPathComponent("server.js").path)
                || fm.fileExists(atPath: dir.appendingPathComponent("index.js").path)
            if scripts.isEmpty && deps.isEmpty && !hasEntryJS {
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .other,
                    command: "",
                    port: 3000,
                    hasExplicitPortConfig: false,
                    entryPoint: nil,
                    isRunnable: false,
                    inferredRole: .frontend,
                    packageKeywords: [],
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: false
                )
            }

            if deps["next"] != nil || rawScriptBody.contains("next dev") {
                let cmd = chosenScriptKey.map { "\(runPrefix)\($0)" } ?? "npx next dev -p 3000"
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .nextjs,
                    command: cmd,
                    port: scriptPort ?? 3000,
                    hasExplicitPortConfig: scriptPort != nil,
                    entryPoint: "package.json",
                    isRunnable: true,
                    inferredRole: nameHintBackend ? .backend : .frontend,
                    packageKeywords: keywords,
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: isMonorepoWrapper
                )
            }

            if deps["@nestjs/core"] != nil || fm.fileExists(atPath: dir.appendingPathComponent("nest-cli.json").path) {
                let cmd = chosenScriptKey.map { "\(runPrefix)\($0)" } ?? "npm run start:dev"
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .nestjs,
                    command: cmd,
                    port: scriptPort ?? 3000,
                    hasExplicitPortConfig: scriptPort != nil,
                    entryPoint: fm.fileExists(atPath: dir.appendingPathComponent("src/main.ts").path) ? "src/main.ts" : "package.json",
                    isRunnable: true,
                    inferredRole: .backend,
                    packageKeywords: keywords,
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: isMonorepoWrapper
                )
            }

            if deps["react"] != nil || deps["vite"] != nil || deps["expo"] != nil || rawScriptBody.contains("vite") {
                let isVite = deps["vite"] != nil || rawScriptBody.contains("vite")
                let defaultPort = deps["expo"] != nil ? 8081 : (isVite ? 5173 : 3000)
                let chosenWeb = (deps["expo"] != nil && scripts["web"] != nil) ? "web" : chosenScriptKey
                let cmd = chosenWeb.map { "\(runPrefix)\($0)" } ?? "npm run dev"
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .react,
                    command: cmd,
                    port: scriptPort ?? defaultPort,
                    hasExplicitPortConfig: scriptPort != nil,
                    entryPoint: "package.json",
                    isRunnable: true,
                    inferredRole: nameHintBackend ? .backend : .frontend,
                    packageKeywords: keywords,
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: isMonorepoWrapper
                )
            }

            let looksLikeBackendPkg = nameHintBackend
                || deps["express"] != nil || deps["fastify"] != nil || deps["koa"] != nil
                || deps["hono"] != nil || deps["@prisma/client"] != nil || deps["mongoose"] != nil
                || deps["typeorm"] != nil || deps["pg"] != nil || deps["mysql2"] != nil
                || fm.fileExists(atPath: dir.appendingPathComponent("server.js").path)
            let inferredRole: ProjectServiceRole = (nameHintFrontend && !looksLikeBackendPkg) ? .frontend : (looksLikeBackendPkg ? .backend : .frontend)

            if let chosenScriptKey {
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .nodejs,
                    command: "\(runPrefix)\(chosenScriptKey)",
                    port: scriptPort ?? 3000,
                    hasExplicitPortConfig: scriptPort != nil,
                    entryPoint: "package.json",
                    isRunnable: true,
                    inferredRole: inferredRole,
                    packageKeywords: keywords,
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: isMonorepoWrapper
                )
            }

            if fm.fileExists(atPath: dir.appendingPathComponent("server.js").path) {
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .nodejs,
                    command: "node server.js",
                    port: 3000,
                    hasExplicitPortConfig: false,
                    entryPoint: "server.js",
                    isRunnable: true,
                    inferredRole: .backend,
                    packageKeywords: keywords,
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: false
                )
            }

            if fm.fileExists(atPath: dir.appendingPathComponent("index.js").path) {
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .nodejs,
                    command: "node index.js",
                    port: 3000,
                    hasExplicitPortConfig: false,
                    entryPoint: "index.js",
                    isRunnable: true,
                    inferredRole: inferredRole,
                    packageKeywords: keywords,
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: false
                )
            }
        }

        // 4. Python frameworks (only real web apps — never fall back to http.server directory listing for scripts/empty dirs)
        if fm.fileExists(atPath: dir.appendingPathComponent("manage.py").path) {
            return CandidateInspection(
                url: dir,
                relativePath: rel,
                framework: .python,
                command: "python3 manage.py runserver 127.0.0.1:8000",
                port: 8000,
                hasExplicitPortConfig: false,
                entryPoint: "manage.py",
                isRunnable: true,
                inferredRole: .backend,
                packageKeywords: ["python", "django"],
                envEntries: envEntries,
                hasOwnEnvFile: hasEnv,
                isWrapperOnly: false
            )
        }

        if fm.fileExists(atPath: dir.appendingPathComponent("main.py").path)
            || fm.fileExists(atPath: dir.appendingPathComponent("app.py").path) {
            let reqText = (try? String(contentsOf: dir.appendingPathComponent("requirements.txt"), encoding: .utf8)) ?? ""
            if reqText.localizedCaseInsensitiveContains("fastapi") || reqText.localizedCaseInsensitiveContains("uvicorn") {
                let mod = fm.fileExists(atPath: dir.appendingPathComponent("main.py").path) ? "main:app" : "app:app"
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .python,
                    command: "python3 -m uvicorn \(mod) --host 127.0.0.1 --port 8000 --reload",
                    port: 8000,
                    hasExplicitPortConfig: false,
                    entryPoint: fm.fileExists(atPath: dir.appendingPathComponent("main.py").path) ? "main.py" : "app.py",
                    isRunnable: true,
                    inferredRole: .backend,
                    packageKeywords: ["python", "fastapi"],
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: false
                )
            }
            if reqText.localizedCaseInsensitiveContains("flask") {
                return CandidateInspection(
                    url: dir,
                    relativePath: rel,
                    framework: .python,
                    command: "python3 -m flask run --host=127.0.0.1 --port=5000",
                    port: 5000,
                    hasExplicitPortConfig: false,
                    entryPoint: fm.fileExists(atPath: dir.appendingPathComponent("app.py").path) ? "app.py" : "main.py",
                    isRunnable: true,
                    inferredRole: .backend,
                    packageKeywords: ["python", "flask"],
                    envEntries: envEntries,
                    hasOwnEnvFile: hasEnv,
                    isWrapperOnly: false
                )
            }
        }

        // 5. Static Website (ONLY when index.html actually exists — never show raw directory listing!)
        if fm.fileExists(atPath: dir.appendingPathComponent("index.html").path) {
            return CandidateInspection(
                url: dir,
                relativePath: rel,
                framework: .staticWeb,
                command: "python3 -m http.server 8080 --bind 127.0.0.1",
                port: 8080,
                hasExplicitPortConfig: false,
                entryPoint: "index.html",
                isRunnable: true,
                inferredRole: .frontend,
                packageKeywords: ["static"],
                envEntries: envEntries,
                hasOwnEnvFile: hasEnv,
                isWrapperOnly: false
            )
        }

        // Unrecognized/non-web folder (docs, mobile source, libraries): explicitly NOT runnable via http.server directory listing
        return CandidateInspection(
            url: dir,
            relativePath: rel,
            framework: .other,
            command: "",
            port: 3000,
            hasExplicitPortConfig: false,
            entryPoint: nil,
            isRunnable: false,
            inferredRole: nameHintBackend ? .backend : .frontend,
            packageKeywords: [],
            envEntries: envEntries,
            hasOwnEnvFile: hasEnv,
            isWrapperOnly: false
        )
    }

    public static func detectFrameworkAndCommand(in dir: URL) -> (framework: ProjectFramework, command: String, port: Int) {
        let info = analyzeSingleDirectory(rootURL: dir, targetURL: dir)
        return (info.framework, info.command, info.port)
    }

    public static func applyPortToCommand(_ baseCommand: String, framework: ProjectFramework, port: Int) -> String {
        guard !baseCommand.isEmpty else { return "" }
        switch framework {
        case .laravel:
            return "php artisan serve --host=127.0.0.1 --port=\(port)"
        case .php:
            if baseCommand.contains("-t public") {
                return "php -S 127.0.0.1:\(port) -t public"
            }
            return "php -S 127.0.0.1:\(port)"
        case .python:
            if baseCommand.contains("manage.py runserver") {
                return "python3 manage.py runserver 127.0.0.1:\(port)"
            }
            if baseCommand.contains("uvicorn") {
                return baseCommand.replacingOccurrences(of: "--port [0-9]+", with: "--port \(port)", options: .regularExpression)
            }
            if baseCommand.contains("flask run") {
                return baseCommand.replacingOccurrences(of: "--port=[0-9]+", with: "--port=\(port)", options: .regularExpression)
            }
            return baseCommand
        case .staticWeb:
            return "python3 -m http.server \(port) --bind 127.0.0.1"
        case .nextjs:
            if baseCommand.contains(" -p ") || baseCommand.contains("--port") {
                return baseCommand
                    .replacingOccurrences(of: "-p [0-9]+", with: "-p \(port)", options: .regularExpression)
                    .replacingOccurrences(of: "--port [0-9]+", with: "--port \(port)", options: .regularExpression)
            }
            if baseCommand.hasPrefix("npm run ") {
                return "\(baseCommand) -- -p \(port)"
            }
            if baseCommand.hasPrefix("pnpm ") || baseCommand.hasPrefix("yarn ") || baseCommand.hasPrefix("bun ") || baseCommand.contains("next dev") {
                return "\(baseCommand) -p \(port)"
            }
            return baseCommand
        case .react:
            if baseCommand.contains("--port") {
                return baseCommand.replacingOccurrences(of: "--port[= ][0-9]+", with: "--port \(port)", options: .regularExpression)
            }
            if baseCommand.contains("vite") || (baseCommand.hasPrefix("npm run dev") && framework == .react) {
                if baseCommand.hasPrefix("npm run ") {
                    return "\(baseCommand) -- --port \(port)"
                }
                if baseCommand.hasPrefix("pnpm ") || baseCommand.hasPrefix("yarn ") || baseCommand.hasPrefix("bun ") {
                    return "\(baseCommand) --port \(port)"
                }
            }
            return baseCommand
        case .nodejs, .nestjs, .other:
            return baseCommand
        }
    }

    private static func relativeSubpath(from root: URL, to child: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let childPath = child.standardizedFileURL.path
        if childPath == rootPath { return "." }
        if childPath.hasPrefix(rootPath + "/") {
            return String(childPath.dropFirst(rootPath.count + 1))
        }
        return child.lastPathComponent
    }

    private static func extractPortFromScript(_ script: String) -> Int? {
        let patterns = [
            "(?:--port|-p)(?:=|\\s+)([0-9]{2,5})",
            "PORT=([0-9]{2,5})"
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let match = regex.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
               let range = Range(match.range(at: 1), in: script),
               let val = Int(script[range]), (1024...65535).contains(val) {
                return val
            }
        }
        return nil
    }

    private static func extractAPIUrlPortHint(from envMap: [String: String]) -> Int? {
        let keys = ["NEXT_PUBLIC_API_URL", "VITE_API_URL", "REACT_APP_API_URL", "API_URL"]
        for k in keys {
            if let raw = envMap[k],
               let url = URL(string: raw),
               let host = url.host?.lowercased(),
               (host == "localhost" || host == "127.0.0.1"),
               let p = url.port, (1024...65535).contains(p) {
                return p
            }
        }
        return nil
    }

    private static func parseEnvHierarchy(in dir: URL) -> [ProjectEnvEntry] {
        var entries: [ProjectEnvEntry] = []
        for file in [".env", ".env.local", ".env.development"] {
            let url = dir.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: url.path) {
                entries.append(contentsOf: parseEnvFile(at: url))
            }
        }
        return entries
    }

    private static func buildEnvMap(from entries: [ProjectEnvEntry]) -> [String: String] {
        Dictionary(
            entries.filter { !$0.isCommentOrBlank }.map { ($0.key, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
    }

    private static func detectDatabaseRequirements(
        rootURL: URL,
        backendURL: URL?,
        frontendURL: URL?,
        envMap: [String: String],
        dbLink: EnvDatabaseLink?
    ) -> [String] {
        var reqs: [String] = []
        func add(_ item: String) {
            if !reqs.contains(item) { reqs.append(item) }
        }
        if let dbLink {
            add(dbLink.engine.displayName)
        }

        let scanDirs = [rootURL, backendURL, frontendURL].compactMap { $0 }
        let fm = FileManager.default
        for d in scanDirs {
            let pkg = d.appendingPathComponent("package.json")
            if let data = try? Data(contentsOf: pkg), let text = String(data: data, encoding: .utf8)?.lowercased() {
                if text.contains("\"pg\"") || text.contains("postgres") { add("PostgreSQL") }
                if text.contains("mysql2") || text.contains("\"mysql\"") { add("MySQL") }
                if text.contains("mariadb") { add("MariaDB") }
                if text.contains("mongoose") || text.contains("\"mongodb\"") { add("MongoDB") }
                if text.contains("redis") || text.contains("bullmq") || text.contains("ioredis") { add("Redis") }
                if text.contains("prisma") { add("Prisma") }
                if text.contains("drizzle-orm") { add("Drizzle") }
                if text.contains("typeorm") { add("TypeORM") }
            }
            let prismaSchema = d.appendingPathComponent("prisma/schema.prisma")
            if fm.fileExists(atPath: prismaSchema.path),
               let schemaText = try? String(contentsOf: prismaSchema, encoding: .utf8).lowercased() {
                if schemaText.contains("postgresql") { add("PostgreSQL") }
                else if schemaText.contains("mysql") { add("MySQL") }
                else if schemaText.contains("sqlite") { add("SQLite") }
                add("Prisma")
            }
            if let composerText = try? String(contentsOf: d.appendingPathComponent("composer.json"), encoding: .utf8).lowercased() {
                if composerText.contains("laravel/framework") {
                    let conn = envMap["DB_CONNECTION"]?.lowercased() ?? ""
                    if conn.contains("pgsql") { add("PostgreSQL") }
                    else if conn.contains("mariadb") { add("MariaDB") }
                    else if conn.contains("mysql") || !conn.isEmpty { add("MySQL") }
                }
            }
        }
        return reqs
    }

    private static func checkDependenciesPresent(in dir: URL, framework: ProjectFramework) -> Bool {
        let fm = FileManager.default
        switch framework {
        case .react, .nextjs, .nodejs, .nestjs:
            if fm.fileExists(atPath: dir.appendingPathComponent("package.json").path) {
                if fm.fileExists(atPath: dir.appendingPathComponent("node_modules").path) {
                    return true
                }
                // Check parent workspace root node_modules for monorepos (e.g. pnpm workspaces)
                let parentNM = dir.deletingLastPathComponent().appendingPathComponent("node_modules")
                return fm.fileExists(atPath: parentNM.path)
            }
            return true
        case .laravel:
            return fm.fileExists(atPath: dir.appendingPathComponent("vendor").path)
        case .php:
            if fm.fileExists(atPath: dir.appendingPathComponent("composer.json").path) {
                return fm.fileExists(atPath: dir.appendingPathComponent("vendor").path)
            }
            return true
        default:
            return true
        }
    }

    private static func locateEnvFile(rootURL: URL, workingURL: URL) -> URL? {
        let workEnv = workingURL.appendingPathComponent(".env")
        if FileManager.default.fileExists(atPath: workEnv.path) {
            return workEnv
        }
        let rootEnv = rootURL.appendingPathComponent(".env")
        if FileManager.default.fileExists(atPath: rootEnv.path) {
            return rootEnv
        }
        return nil
    }

    // MARK: - .env Parsing, Safe Saving & DB Link Extraction

    public static func parseEnvFile(at url: URL) -> [ProjectEnvEntry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines).map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                return ProjectEnvEntry(key: "", value: "", isCommentOrBlank: true, rawLine: line)
            }
            guard let eqIdx = line.firstIndex(of: "=") else {
                return ProjectEnvEntry(key: "", value: "", isCommentOrBlank: true, rawLine: line)
            }
            let key = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            var val = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                if val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
            }
            return ProjectEnvEntry(key: key, value: val, isCommentOrBlank: false, rawLine: line)
        }
    }

    public static func serializeEnvEntries(_ entries: [ProjectEnvEntry]) -> String {
        entries.map { entry in
            if entry.isCommentOrBlank {
                return entry.rawLine
            }
            let needsQuotes = entry.value.contains(" ") || entry.value.contains("#")
            let formattedVal = needsQuotes ? "\"\(entry.value)\"" : entry.value
            return "\(entry.key)=\(formattedVal)"
        }.joined(separator: "\n") + "\n"
    }

    public static func saveEnvEntries(
        _ entries: [ProjectEnvEntry],
        to envURL: URL,
        baseRoot: URL = defaultProjectsRoot,
        confirmOverwrite: Bool
    ) throws {
        let validURL = try validatePathInsideProjects(envURL, baseRoot: baseRoot)
        if FileManager.default.fileExists(atPath: validURL.path) && !confirmOverwrite {
            throw ProjectError.envAlreadyExists(validURL.path)
        }
        let serialized = serializeEnvEntries(entries)
        try serialized.write(to: validURL, atomically: true, encoding: .utf8)
    }

    public static func parseDatabaseLink(from env: [String: String]) -> EnvDatabaseLink? {
        if let dbURLStr = env["DATABASE_URL"], let url = URL(string: dbURLStr),
           let scheme = url.scheme?.lowercased() {
            let engine: DatabaseEngineType?
            if scheme.contains("postgres") { engine = .postgresql }
            else if scheme.contains("mariadb") { engine = .mariadb }
            else if scheme.contains("mysql") { engine = .mysql }
            else { engine = nil }

            if let engine {
                let dbName = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !dbName.isEmpty {
                    return EnvDatabaseLink(
                        engine: engine,
                        host: url.host ?? "127.0.0.1",
                        port: url.port ?? engine.defaultPort,
                        databaseName: dbName,
                        username: url.user ?? engine.defaultUsername
                    )
                }
            }
        }

        let conn = (env["DB_CONNECTION"] ?? env["DB_CLIENT"] ?? env["DB_TYPE"] ?? "").lowercased()
        guard let dbName = env["DB_DATABASE"] ?? env["DB_NAME"] ?? env["POSTGRES_DB"] ?? env["MYSQL_DATABASE"],
              !dbName.isEmpty else {
            return nil
        }

        let engine: DatabaseEngineType
        if conn.contains("pgsql") || conn.contains("postgres") {
            engine = .postgresql
        } else if conn.contains("mariadb") {
            engine = .mariadb
        } else if conn.contains("mysql") {
            engine = .mysql
        } else {
            return nil
        }

        return EnvDatabaseLink(
            engine: engine,
            host: env["DB_HOST"] ?? "127.0.0.1",
            port: env["DB_PORT"].flatMap(Int.init) ?? engine.defaultPort,
            databaseName: dbName,
            username: env["DB_USERNAME"] ?? env["DB_USER"] ?? engine.defaultUsername
        )
    }

    public static func configureDatabaseEnv(
        at projectDir: URL,
        baseRoot: URL = defaultProjectsRoot,
        engine: DatabaseEngineType,
        host: String,
        port: Int,
        databaseName: String,
        username: String,
        password: String,
        confirmOverwriteExistingEnv: Bool
    ) throws {
        let validDir = try validatePathInsideProjects(projectDir, baseRoot: baseRoot)
        let envURL = validDir.appendingPathComponent(".env")
        let exampleURL = validDir.appendingPathComponent(".env.example")

        let envExists = FileManager.default.fileExists(atPath: envURL.path)
        if envExists && !confirmOverwriteExistingEnv {
            throw ProjectError.envAlreadyExists(envURL.path)
        }

        var entries: [ProjectEnvEntry]
        if envExists {
            entries = parseEnvFile(at: envURL)
        } else if FileManager.default.fileExists(atPath: exampleURL.path) {
            entries = parseEnvFile(at: exampleURL)
        } else {
            entries = [
                ProjectEnvEntry(key: "APP_NAME", value: validDir.lastPathComponent),
                ProjectEnvEntry(key: "APP_ENV", value: "local"),
                ProjectEnvEntry(key: "APP_URL", value: "http://127.0.0.1:8000")
            ]
        }

        let updates: [(String, String)] = [
            ("DB_CONNECTION", engine.laravelConnectionName),
            ("DB_HOST", host),
            ("DB_PORT", "\(port)"),
            ("DB_DATABASE", databaseName),
            ("DB_USERNAME", username),
            ("DB_PASSWORD", password)
        ]

        for (k, v) in updates {
            if let idx = entries.firstIndex(where: { !$0.isCommentOrBlank && $0.key == k }) {
                entries[idx].value = v
            } else {
                entries.append(ProjectEnvEntry(key: k, value: v))
            }
        }

        let text = serializeEnvEntries(entries)
        try text.write(to: envURL, atomically: true, encoding: .utf8)
    }

    // MARK: - VS Code, Port Conflicts, Health Check, Batched LSOF

    public static func openInVSCode(projectURL: URL) throws {
        if let codeBin = RuntimeEnvironmentService.resolveExecutable("code") {
            let res = RuntimeEnvironmentService.runCommand(executablePath: codeBin, arguments: [projectURL.path], timeoutSeconds: 8)
            if res.exitCode == 0 { return }
        }
        let vscodeApp = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        guard FileManager.default.fileExists(atPath: vscodeApp.path) else {
            throw ProjectError.missingRuntime("Visual Studio Code")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", vscodeApp.path, projectURL.path]
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
    }

    public static func openFileInVSCode(
        fileURL: URL,
        line: Int = 1,
        column: Int = 1,
        projectRoot: URL? = nil
    ) throws {
        let clampedLine = max(1, line)
        let clampedCol = max(1, column)
        let gotoArg = "\(fileURL.path):\(clampedLine):\(clampedCol)"

        if let codeBin = RuntimeEnvironmentService.resolveExecutable("code") {
            var args: [String] = []
            if let root = projectRoot {
                args.append(contentsOf: ["--reuse-window", root.path])
            }
            args.append(contentsOf: ["--goto", gotoArg])
            let res = RuntimeEnvironmentService.runCommand(executablePath: codeBin, arguments: args, timeoutSeconds: 8)
            if res.exitCode == 0 { return }
        }
        let vscodeApp = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        guard FileManager.default.fileExists(atPath: vscodeApp.path) else {
            throw ProjectError.missingRuntime("Visual Studio Code")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = projectRoot.map { ["-a", vscodeApp.path, $0.path, fileURL.path] } ?? ["-a", vscodeApp.path, fileURL.path]
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
    }

    public static func openInClaudeApp(projectURL: URL) throws {
        let claudeApp = URL(fileURLWithPath: "/Applications/Claude.app")
        guard FileManager.default.fileExists(atPath: claudeApp.path) else {
            throw ProjectError.missingRuntime("Claude (/Applications/Claude.app)")
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", claudeApp.path, projectURL.path]
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
    }

    public static func detectPortConflict(port: Int, activePorts: [PortEntry]? = nil) -> ProjectPortConflict? {
        let list = activePorts ?? PortManagerService.listPorts(includeAllStates: false)
        guard let hit = list.first(where: { $0.port == port && $0.portProtocol == "TCP" && $0.state == "LISTEN" }) else {
            return nil
        }
        return ProjectPortConflict(
            port: port,
            pid: hit.pid,
            processName: hit.processName,
            applicationName: hit.applicationName,
            isProtected: hit.isSystemProtected || hit.isSelfProcess
        )
    }

    public static func findAvailablePort(startingAt preferred: Int, excluding: Set<Int> = [], activePorts: [PortEntry]? = nil) -> Int {
        var used = Set((activePorts ?? PortManagerService.listPorts(includeAllStates: false)).map(\.port))
        used.formUnion(excluding)
        var candidate = max(1024, preferred)
        while candidate < 65000 {
            if !used.contains(candidate) {
                return candidate
            }
            candidate += 1
        }
        return preferred
    }

    public static func runHealthCheck(
        for project: ManagedProject,
        toolchain: DetectedToolchain,
        dbProfiles: [DatabaseConnectionProfile]
    ) -> ProjectHealthReport {
        var issues: [ProjectHealthIssue] = []
        let fm = FileManager.default

        if !project.hasRunnableServer {
            issues.append(ProjectHealthIssue(
                severity: .warning,
                title: "No web server manifest found",
                detail: "Add package.json scripts, artisan, index.php, or index.html if you want OneMac to run this project."
            ))
        }

        let targetComponents = project.components
        for comp in targetComponents {
            let roleLabel = project.isUnifiedFullStack ? "[\(comp.role.displayName)] " : ""
            switch comp.framework {
            case .react, .nextjs, .nodejs, .nestjs:
                if !toolchain.status(for: "node").isInstalled {
                    issues.append(ProjectHealthIssue(severity: .error, title: "\(roleLabel)Node.js missing", detail: "Install Node.js via Homebrew or nvm."))
                }
                if !comp.hasDependencies {
                    issues.append(ProjectHealthIssue(severity: .error, title: "\(roleLabel)node_modules missing", detail: "Run `npm install` in \(comp.relativePath) before starting."))
                }
            case .laravel, .php:
                if !toolchain.status(for: "php").isInstalled {
                    issues.append(ProjectHealthIssue(severity: .error, title: "\(roleLabel)PHP missing", detail: "Install PHP via Homebrew or Laravel Herd."))
                }
                if comp.framework == .laravel && !toolchain.status(for: "composer").isInstalled {
                    issues.append(ProjectHealthIssue(severity: .warning, title: "\(roleLabel)Composer missing", detail: "Composer manages Laravel packages."))
                }
                if !comp.hasDependencies {
                    issues.append(ProjectHealthIssue(severity: .error, title: "\(roleLabel)vendor missing", detail: "Run `composer install` in \(comp.relativePath)."))
                }
                if let phpBin = toolchain.status(for: "php").executablePath {
                    let targetFile = fm.fileExists(atPath: comp.directoryURL.appendingPathComponent("artisan").path)
                        ? comp.directoryURL.appendingPathComponent("artisan")
                        : (fm.fileExists(atPath: comp.directoryURL.appendingPathComponent("public/index.php").path)
                            ? comp.directoryURL.appendingPathComponent("public/index.php")
                            : comp.directoryURL.appendingPathComponent("index.php"))
                    if fm.fileExists(atPath: targetFile.path) {
                        let lint = RuntimeEnvironmentService.runCommand(executablePath: phpBin, arguments: ["-l", targetFile.path], timeoutSeconds: 5)
                        if lint.exitCode != 0 {
                            issues.append(ProjectHealthIssue(severity: .error, title: "\(roleLabel)PHP Syntax Error", detail: lint.stderr.isEmpty ? lint.stdout : lint.stderr))
                        }
                    }
                }
            case .python:
                if !toolchain.status(for: "python3").isInstalled {
                    issues.append(ProjectHealthIssue(severity: .error, title: "\(roleLabel)Python 3 missing", detail: "Install Python 3."))
                }
            default:
                break
            }

            let exExists = fm.fileExists(atPath: comp.directoryURL.appendingPathComponent(".env.example").path)
            if !comp.hasEnvFile && exExists {
                issues.append(ProjectHealthIssue(severity: .warning, title: "\(roleLabel).env missing", detail: ".env.example exists in \(comp.relativePath), but .env has not been created."))
            }
        }

        if let dbLink = project.databaseLink {
            let matchingProfile = dbProfiles.first(where: { $0.engine == dbLink.engine && $0.port == dbLink.port })
                ?? DatabaseConnectionProfile(id: "health-\(dbLink.engine.rawValue)", name: dbLink.engine.displayName, engine: dbLink.engine, host: dbLink.host, port: dbLink.port, username: dbLink.username)
            let testRes = DatabaseServiceManager.testConnection(profile: matchingProfile, password: DatabaseKeychainStore.loadPassword(forProfileId: matchingProfile.id))
            if case .failure(let err) = testRes {
                issues.append(ProjectHealthIssue(severity: .warning, title: "Database connection failed (\(dbLink.databaseName))", detail: err.localizedDescription))
            } else {
                issues.append(ProjectHealthIssue(severity: .ok, title: "Database '\(dbLink.databaseName)' reachable", detail: "\(dbLink.engine.displayName) on \(dbLink.host):\(dbLink.port)"))
            }
        }

        if issues.isEmpty {
            issues.append(ProjectHealthIssue(severity: .ok, title: "All checks passed", detail: "Runtime, dependencies, and environment look healthy."))
        }

        return ProjectHealthReport(
            hasDependencies: project.hasDependencies,
            hasEnvFile: project.hasEnvFile,
            issues: issues
        )
    }

    // MARK: - Templates & Backups

    public static func loadTemplates(from fileURL: URL = defaultTemplatesFile) -> [ProjectTemplate] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ProjectTemplate].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func saveTemplates(_ templates: [ProjectTemplate], to fileURL: URL = defaultTemplatesFile) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(templates)
        try data.write(to: fileURL, options: .atomic)
    }

    public static func createTemplate(from project: ManagedProject, name: String) -> ProjectTemplate {
        let envURL = locateEnvFile(rootURL: project.rootURL, workingURL: project.workingURL)
        var nonSecretEnv: [String: String] = [:]
        if let envURL {
            for item in parseEnvFile(at: envURL) where !item.isCommentOrBlank {
                let lower = item.key.lowercased()
                let isSecret = lower.contains("password") || lower.contains("secret") || lower.contains("token") || lower.contains("key")
                nonSecretEnv[item.key] = isSecret ? "" : item.value
            }
        }
        let dbOpt: ProjectDatabaseOption = {
            switch project.databaseLink?.engine {
            case .mysql: return .mysql
            case .mariadb: return .mariadb
            case .postgresql: return .postgresql
            case nil: return .none
            }
        }()
        return ProjectTemplate(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            framework: project.framework,
            devCommand: project.devCommand,
            defaultPort: project.preferredPort,
            databaseOption: dbOpt,
            envTemplateKeys: nonSecretEnv
        )
    }

    public static func createBackup(
        for project: ManagedProject,
        backupsRoot: URL = defaultBackupsDirectory,
        baseProjectsRoot: URL = defaultProjectsRoot
    ) throws -> ProjectBackupArchive {
        let validRoot = try validatePathInsideProjects(project.rootURL, baseRoot: baseProjectsRoot)
        let projectBackupDir = backupsRoot.appendingPathComponent(project.name, isDirectory: true)
        try FileManager.default.createDirectory(at: projectBackupDir, withIntermediateDirectories: true)

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let archiveName = "\(project.name)-\(fmt.string(from: Date())).tar.gz"
        let archiveURL = projectBackupDir.appendingPathComponent(archiveName)

        let res = RuntimeEnvironmentService.runCommand(
            executablePath: "/usr/bin/tar",
            arguments: [
                "--exclude=node_modules",
                "--exclude=vendor",
                "-czf",
                archiveURL.path,
                "-C",
                validRoot.deletingLastPathComponent().path,
                validRoot.lastPathComponent
            ],
            timeoutSeconds: 180
        )
        if res.exitCode != 0 {
            throw ProjectError.commandFailed(res.stderr.isEmpty ? "Backup failed" : res.stderr)
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: archiveURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return ProjectBackupArchive(projectName: project.name, archiveURL: archiveURL, createdAt: Date(), sizeBytes: size)
    }

    public static func listBackups(for projectName: String, backupsRoot: URL = defaultBackupsDirectory) -> [ProjectBackupArchive] {
        let dir = backupsRoot.appendingPathComponent(projectName, isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { $0.path.hasSuffix(".tar.gz") }
            .compactMap { url -> ProjectBackupArchive? in
                let vals = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                return ProjectBackupArchive(
                    projectName: projectName,
                    archiveURL: url,
                    createdAt: vals?.creationDate ?? Date(),
                    sizeBytes: Int64(vals?.fileSize ?? 0)
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public static func restoreBackup(
        _ archive: ProjectBackupArchive,
        targetProjectsRoot: URL = defaultProjectsRoot
    ) throws {
        guard FileManager.default.isReadableFile(atPath: archive.archiveURL.path) else {
            throw ProjectError.commandFailed("Backup archive missing: \(archive.archiveURL.path)")
        }
        let validName = try validateProjectName(archive.projectName)
        let destDir = targetProjectsRoot.appendingPathComponent(validName, isDirectory: true)
        _ = try validatePathInsideProjects(destDir, baseRoot: targetProjectsRoot)

        let listRes = RuntimeEnvironmentService.runCommand(
            executablePath: "/usr/bin/tar",
            arguments: ["-tzf", archive.archiveURL.path],
            timeoutSeconds: 30
        )
        guard listRes.exitCode == 0 else {
            throw ProjectError.commandFailed("Corrupt backup archive.")
        }
        for line in listRes.stdout.split(whereSeparator: \.isNewline) {
            let entry = String(line)
            if entry.hasPrefix("/") || entry.contains("../") {
                throw ProjectError.outsideProjectsDirectory(entry)
            }
        }

        let res = RuntimeEnvironmentService.runCommand(
            executablePath: "/usr/bin/tar",
            arguments: ["-xzf", archive.archiveURL.path, "-C", targetProjectsRoot.path],
            timeoutSeconds: 180
        )
        if res.exitCode != 0 {
            throw ProjectError.commandFailed(res.stderr.isEmpty ? "Restore failed" : res.stderr)
        }
    }

    // MARK: - Process Tree & CWD Helpers

    public static func resolveProcessWorkingDirectories(pids: [Int32]) -> [Int32: String] {
        guard !pids.isEmpty else { return [:] }
        let pidList = pids.map(String.init).joined(separator: ",")
        let res = RuntimeEnvironmentService.runCommand(
            executablePath: "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-p", pidList, "-d", "cwd", "-Fn"],
            timeoutSeconds: 5
        )
        var map: [Int32: String] = [:]
        var currentPid: Int32?
        for line in res.stdout.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("p"), let pid = Int32(line.dropFirst()) {
                currentPid = pid
            } else if line.hasPrefix("n"), let pid = currentPid {
                let path = String(line.dropFirst())
                let resolved = resolveCanonicalURL(URL(fileURLWithPath: path)).path
                map[pid] = resolved
            }
        }
        return map
    }

    public static func terminateManagedProcessTree(rootPid: Int32) {
        guard rootPid > 1, rootPid != getpid() else { return }
        var mutablePids = collectDescendantPids(rootPid: rootPid)
        mutablePids.append(rootPid)
        let pids = mutablePids
        for pid in pids where pid > 1 && pid != getpid() {
            _ = kill(pid, SIGTERM)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) {
            for pid in pids where pid > 1 && pid != getpid() {
                if kill(pid, 0) == 0 {
                    _ = kill(pid, SIGKILL)
                }
            }
        }
    }

    private static func collectDescendantPids(rootPid: Int32) -> [Int32] {
        var collected: [Int32] = []
        let res = RuntimeEnvironmentService.runCommand(
            executablePath: "/usr/bin/pgrep",
            arguments: ["-P", "\(rootPid)"],
            timeoutSeconds: 2
        )
        for line in res.stdout.split(whereSeparator: \.isNewline) {
            if let child = Int32(line.trimmingCharacters(in: .whitespaces)) {
                collected.append(contentsOf: collectDescendantPids(rootPid: child))
                collected.append(child)
            }
        }
        return collected
    }
}
