import Foundation
import SwiftUI
import AppKit

public enum ProjectTerminalTarget: String, CaseIterable, Identifiable, Sendable {
    case workspace
    case backend
    case frontend
    case database

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .workspace: return "Workspace"
        case .backend: return "Backend"
        case .frontend: return "Frontend"
        case .database: return "Database"
        }
    }
}

public enum ProjectTerminalLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case splitAll
    case singleFocus

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .splitAll: return "Multi Split"
        case .singleFocus: return "Single Focus"
        }
    }
}

public struct ProjectTerminalTab: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let target: ProjectTerminalTarget
    public let directory: URL
    public let sessionKey: String
    public let extraEnvironment: [String: String]

    public init(
        id: UUID = UUID(),
        title: String,
        target: ProjectTerminalTarget,
        directory: URL,
        sessionKey: String,
        extraEnvironment: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.target = target
        self.directory = directory
        self.sessionKey = sessionKey
        self.extraEnvironment = extraEnvironment
    }
}

public enum ProjectFilesMapMode: String, CaseIterable, Identifiable, Sendable {
    case editor
    case map
    case split

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .editor: return "Editor"
        case .map: return "Project Map"
        case .split: return "Split"
        }
    }
}

public enum ProjectEnvScope: String, CaseIterable, Identifiable, Sendable {
    case backend
    case frontend
    case root

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .backend: return "Backend .env"
        case .frontend: return "Frontend .env"
        case .root: return "Root .env"
        }
    }
}

@MainActor
public final class ProjectHubCoordinator: ObservableObject {
    @Published public var projects: [ManagedProject] = []
    @Published public var selectedProjectId: String? = nil
    @Published public var searchQuery = ""
    @Published public var frameworkFilter: ProjectFramework? = nil
    @Published public var runningOnlyFilter = false
    @Published public var selectedDetailTab: Int = 0 // 0=Overview, 1=Files, 2=Terminal, 3=Git, 4=Env, 5=Database, 6=Health & Backup
    @Published public var activeComponentScope: ProjectServiceRole? = nil

    // Collapsible & drag-resizable Project Hub panes
    @Published public var showProjectListPane = true
    @Published public var showProjectFeatureSidebar = true
    @Published public var projectListWidth: CGFloat = 290
    @Published public var projectFeatureSidebarWidth: CGFloat = 216
    @Published public var fileExplorerWidth: CGFloat = 225

    @Published public var toolchain: DetectedToolchain = DetectedToolchain(tools: [:])
    @Published public var geminiGlobalStatus: GeminiGlobalSnapshot? = nil
    @Published public var isRefreshing = false
    @Published public var statusMessage: String? = nil
    @Published public var errorMessage: String? = nil

    // Per-project logs, integrated PTY multi-terminal pool, files editor, env, git, health, backups
    @Published public var projectServerLogs: [String: String] = [:]
    @Published public var terminalLogs: [String: String] = [:]
    @Published public var terminalInputs: [String: String] = [:]
    @Published public var terminalBusyProjects: Set<String> = []
    @Published public var terminalTabsByProject: [String: [ProjectTerminalTab]] = [:]
    @Published public var activeTerminalTabByProject: [String: UUID] = [:]
    @Published public var terminalLayoutMode: ProjectTerminalLayoutMode = .splitAll
    public let terminalPool = TerminalSessionPool()

    // Inline File Explorer, VS Code Editor & Project Map
    @Published public var currentExplorerDirectory: URL? = nil
    @Published public var explorerNodes: [ProjectFileNode] = []
    @Published public var explorerSearchQuery = ""
    @Published public var showHiddenExplorerFiles = false
    @Published public var openEditorTabs: [URL] = []
    @Published public var selectedEditorFileURL: URL? = nil
    @Published public var editorContent = ""
    @Published public var isEditorDirty = false
    @Published public var editorCursorLine = 1
    @Published public var editorCursorColumn = 1
    @Published public var filesAndMapMode: ProjectFilesMapMode = .editor
    @Published public var projectMap: ProjectMapSnapshot? = nil
    @Published public var showCreateFileSheet = false
    @Published public var newFileNameInput = ""

    // Role-separated Environment (.env) management
    @Published public var selectedEnvScope: ProjectEnvScope = .backend
    @Published public var activeEnvFileURL: URL? = nil
    @Published public var envEntries: [ProjectEnvEntry] = []
    @Published public var newEnvKey = ""
    @Published public var newEnvValue = ""
    @Published public var pendingEnvOverwriteConfirmation = false
    @Published public var pendingDeleteEnvFileURL: URL? = nil

    @Published public var healthReport: ProjectHealthReport? = nil
    @Published public var isRunningHealthCheck = false

    // Git & GitHub workflow (diff review, branch switching, commit rollback, Create PR)
    @Published public var projectGitStatus: LocalGitStatus? = nil
    @Published public var projectGitBranches: [String] = []
    @Published public var projectGitCommits: [GitGraphNode] = []
    @Published public var selectedGitDiffPath: String? = nil
    @Published public var selectedGitDiffText = ""
    @Published public var projectGitReviewSummary: String? = nil
    @Published public var projectGitReviewFindings: [CodeReviewFinding] = []
    @Published public var pendingRollbackCommit: GitGraphNode? = nil
    @Published public var projectCommitMsg = ""
    @Published public var projectNewBranch = ""
    @Published public var detectedGitOrigin: (owner: String, repo: String)? = nil
    @Published public var showCreatePRSheet = false
    @Published public var prTitleInput = ""
    @Published public var prBodyInput = ""
    @Published public var prBaseBranchInput = "main"
    @Published public var isCreatingPR = false
    @Published public var createdPRHTMLURL: String? = nil

    @Published public var templates: [ProjectTemplate] = []
    @Published public var showSaveTemplateSheet = false
    @Published public var saveTemplateName = ""
    @Published public var backups: [ProjectBackupArchive] = []
    @Published public var pendingRestoreBackup: ProjectBackupArchive? = nil

    // Port Conflict Modal / Alert
    @Published public var pendingConflictProject: ManagedProject? = nil
    @Published public var pendingConflictRole: ProjectServiceRole? = nil
    @Published public var pendingPortConflict: ProjectPortConflict? = nil
    @Published public var pendingConflictOpenBrowser = false
    private var pendingConflictChainFrontend = false

    // Clone GitHub Repo Sheet
    @Published public var showCloneSheet = false
    @Published public var cloneRepoURL = ""
    @Published public var cloneFolderName = ""
    @Published public var isCloning = false

    // Create New Project Sheet + Automatic DB Setup
    @Published public var showCreateSheet = false
    @Published public var createName = ""
    @Published public var createFramework: ProjectFramework = .laravel
    @Published public var createSelectedTemplate: ProjectTemplate? = nil
    @Published public var createDatabaseOption: ProjectDatabaseOption = .mysql
    @Published public var createDbProfileId = ""
    @Published public var createRunMigrations = true
    @Published public var createConfirmOverwriteDb = false
    @Published public var createConfirmOverwriteEnv = false
    @Published public var createNeedsDbOverwritePrompt = false
    @Published public var createOverwritePromptMessage = ""
    @Published public var createProgressLog = ""
    @Published public var isCreatingProject = false

    private struct ManagedServerEntry {
        let projectId: String
        let role: ProjectServiceRole
        let process: Process
        var port: Int
        let pid: Int32
    }

    private var componentProcesses: [String: ManagedServerEntry] = [:]
    private var terminalProcesses: [String: Process] = [:]
    private weak var databaseCoordinator: DatabaseCoordinator?
    private weak var githubCoordinator: GitHubCoordinator?
    public let projectsRoot: URL

    public init(projectsRoot: URL = ProjectManagerService.defaultProjectsRoot) {
        self.projectsRoot = projectsRoot
        self.templates = ProjectManagerService.loadTemplates()
    }

    public func bind(databaseCoordinator: DatabaseCoordinator, githubCoordinator: GitHubCoordinator) {
        self.databaseCoordinator = databaseCoordinator
        self.githubCoordinator = githubCoordinator
        databaseCoordinator.setConnectedProjectsProvider { [weak self] in
            guard let self else { return [:] }
            var map: [String: [String]] = [:]
            for proj in self.projects {
                if let dbName = proj.databaseLink?.databaseName.lowercased(), !dbName.isEmpty {
                    map[dbName, default: []].append(proj.name)
                }
            }
            return map
        }
        if createDbProfileId.isEmpty {
            createDbProfileId = databaseCoordinator.profiles.first(where: { $0.engine == .mysql })?.id
                ?? databaseCoordinator.profiles.first?.id
                ?? ""
        }
    }

    public var selectedProject: ManagedProject? {
        guard let id = selectedProjectId else { return nil }
        return projects.first(where: { $0.id == id })
    }

    public var filteredProjects: [ManagedProject] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projects.filter { proj in
            if runningOnlyFilter && proj.runState != .running { return false }
            if let fw = frameworkFilter, !proj.matchesFrameworkFilter(fw) { return false }
            if !q.isEmpty {
                let haystacks = [
                    proj.name.lowercased(),
                    proj.framework.displayName.lowercased(),
                    proj.backend?.framework.displayName.lowercased() ?? "",
                    proj.frontend?.framework.displayName.lowercased() ?? "",
                    proj.backend?.relativePath.lowercased() ?? "",
                    proj.frontend?.relativePath.lowercased() ?? ""
                ]
                if !haystacks.contains(where: { $0.contains(q) }) {
                    return false
                }
            }
            return true
        }
    }

    public var runningProjects: [ManagedProject] {
        projects.filter { $0.runState == .running || $0.runState == .starting }
    }

    // MARK: - Refresh Discovery

    public func refreshAll() {
        isRefreshing = true
        let root = projectsRoot
        var trackedComponents: [String: (pid: Int32, port: Int?)] = [:]
        for (key, entry) in componentProcesses where entry.process.isRunning {
            trackedComponents[key] = (entry.pid, entry.port)
        }

        Task.detached(priority: .utility) {
            let detectedTools = RuntimeEnvironmentService.detectToolchain()
            let gemSnapshot = GeminiIntegrationService.loadGlobalSnapshot()
            let scanned = ProjectManagerService.discoverProjects(
                in: root,
                startedComponents: trackedComponents,
                geminiSnapshot: gemSnapshot
            )
            await MainActor.run {
                self.toolchain = detectedTools
                self.geminiGlobalStatus = gemSnapshot
                self.projects = scanned
                if let sel = self.selectedProjectId, !scanned.contains(where: { $0.id == sel }) {
                    self.selectedProjectId = nil
                }
                self.isRefreshing = false
                if self.selectedProjectId != nil {
                    self.loadSelectedProjectDetails()
                }
            }
        }
    }

    public func selectProject(_ project: ManagedProject) {
        let isSwitching = selectedProjectId != project.id
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            selectedProjectId = project.id
            showProjectFeatureSidebar = true
        }
        if isSwitching {
            openEditorTabs = []
            selectedEditorFileURL = nil
            editorContent = ""
            isEditorDirty = false
            editorCursorLine = 1
            editorCursorColumn = 1
            explorerSearchQuery = ""
            projectMap = nil
        }
        healthReport = nil
        selectedGitDiffPath = nil
        selectedGitDiffText = ""
        projectGitReviewSummary = nil
        projectGitReviewFindings = []
        createdPRHTMLURL = nil
        if let scope = activeComponentScope, project.component(for: scope) == nil {
            activeComponentScope = nil
        }
        // Choose smart initial .env scope
        if project.backend != nil {
            selectedEnvScope = .backend
        } else if project.frontend != nil {
            selectedEnvScope = .frontend
        } else {
            selectedEnvScope = .root
        }
        loadSelectedProjectDetails()
    }

    public func clearProjectSelection() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            selectedProjectId = nil
            showProjectListPane = true
        }
    }

    public func activeComponentDirectory(for project: ManagedProject) -> URL {
        if let scope = activeComponentScope, let comp = project.component(for: scope) {
            return comp.directoryURL
        }
        return project.workingURL
    }

    public func loadSelectedProjectDetails() {
        guard let proj = selectedProject else { return }
        loadEnvEntries(for: proj, scope: selectedEnvScope)
        openDirectoryInExplorer(proj.rootURL, for: proj)
        refreshProjectMap(for: proj)
        backups = ProjectManagerService.listBackups(for: proj.name)
        refreshProjectGit(for: proj)
    }

    public func availableEnvScopes(for project: ManagedProject) -> [ProjectEnvScope] {
        var list: [ProjectEnvScope] = []
        if project.backend != nil { list.append(.backend) }
        if project.frontend != nil { list.append(.frontend) }
        if list.isEmpty || FileManager.default.fileExists(atPath: project.rootURL.appendingPathComponent(".env").path) {
            list.append(.root)
        }
        return list
    }

    public func envDirectoryURL(for project: ManagedProject, scope: ProjectEnvScope) -> URL {
        switch scope {
        case .backend:
            return project.backend?.directoryURL ?? project.workingURL
        case .frontend:
            return project.frontend?.directoryURL ?? project.workingURL
        case .root:
            return project.rootURL
        }
    }

    public func envTargetFileURL(for project: ManagedProject, scope: ProjectEnvScope) -> URL {
        let dir = envDirectoryURL(for: project, scope: scope)
        let primary = dir.appendingPathComponent(".env")
        if FileManager.default.fileExists(atPath: primary.path) {
            return primary
        }
        if scope == .frontend {
            let local = dir.appendingPathComponent(".env.local")
            if FileManager.default.fileExists(atPath: local.path) {
                return local
            }
        }
        return primary
    }

    public func loadEnvEntries(for project: ManagedProject, scope: ProjectEnvScope) {
        selectedEnvScope = scope
        let target = envTargetFileURL(for: project, scope: scope)
        activeEnvFileURL = target
        if FileManager.default.fileExists(atPath: target.path) {
            envEntries = ProjectManagerService.parseEnvFile(at: target)
        } else {
            envEntries = []
        }
    }

    // MARK: - Unified Frontend & Backend Server Lifecycle

    public func openLiveSite(for project: ManagedProject) {
        errorMessage = nil
        guard project.hasRunnableServer else {
            errorMessage = ProjectError.noRunnableServer(project.name).localizedDescription
            return
        }

        let liveProject = projects.first(where: { $0.id == project.id }) ?? project
        if let fe = liveProject.frontend {
            let backendReady = (liveProject.backend == nil) || (liveProject.backend?.runState == .running)
            if fe.runState == .running && backendReady, let url = fe.liveURL {
                NSWorkspace.shared.open(url)
                statusMessage = "Opened Live Site for \(liveProject.name) at \(url.absoluteString)."
                return
            }
        } else if let be = liveProject.backend, be.runState == .running, let url = be.liveURL {
            NSWorkspace.shared.open(url)
            statusMessage = "Opened backend URL for \(liveProject.name) at \(url.absoluteString)."
            return
        }

        startProject(liveProject, openInBrowserWhenReady: true)
    }

    public func startProject(_ project: ManagedProject, openInBrowserWhenReady: Bool = false) {
        errorMessage = nil
        let live = projects.first(where: { $0.id == project.id }) ?? project
        guard live.hasRunnableServer else {
            errorMessage = ProjectError.noRunnableServer(live.name).localizedDescription
            return
        }

        // Unified frontend + backend: ALWAYS ensure backend starts FIRST and succeeds before frontend launches
        if let backend = live.backend, let frontend = live.frontend {
            if backend.runState == .running && frontend.runState == .running {
                if openInBrowserWhenReady, let url = frontend.liveURL {
                    NSWorkspace.shared.open(url)
                }
                return
            }
            if backend.runState != .running {
                startSingleComponentFlow(
                    backend,
                    in: live,
                    openInBrowserWhenReady: openInBrowserWhenReady,
                    chainFrontendAfterBackend: true,
                    portOverride: nil
                )
            } else {
                startSingleComponentFlow(
                    frontend,
                    in: live,
                    openInBrowserWhenReady: openInBrowserWhenReady,
                    chainFrontendAfterBackend: false,
                    portOverride: nil
                )
            }
            return
        }

        if let comp = live.frontend ?? live.backend {
            if comp.runState == .running {
                if openInBrowserWhenReady, let url = comp.liveURL {
                    NSWorkspace.shared.open(url)
                }
                return
            }
            startSingleComponentFlow(
                comp,
                in: live,
                openInBrowserWhenReady: openInBrowserWhenReady,
                chainFrontendAfterBackend: false,
                portOverride: nil
            )
        }
    }

    public func startComponent(_ component: ProjectServiceComponent, in project: ManagedProject, openInBrowserWhenReady: Bool = false) {
        errorMessage = nil
        let live = projects.first(where: { $0.id == project.id }) ?? project

        // Rule: Do not run Frontend without Backend
        if component.role == .frontend, let backend = live.backend, backend.runState != .running {
            statusMessage = "Starting Backend first before Frontend for \(live.name)…"
            startSingleComponentFlow(
                backend,
                in: live,
                openInBrowserWhenReady: openInBrowserWhenReady,
                chainFrontendAfterBackend: true,
                portOverride: nil
            )
            return
        }

        startSingleComponentFlow(
            component,
            in: live,
            openInBrowserWhenReady: openInBrowserWhenReady,
            chainFrontendAfterBackend: false,
            portOverride: nil
        )
    }

    private func startSingleComponentFlow(
        _ component: ProjectServiceComponent,
        in project: ManagedProject,
        openInBrowserWhenReady: Bool,
        chainFrontendAfterBackend: Bool,
        portOverride: Int?
    ) {
        let key = ProjectManagerService.componentKey(projectId: project.id, role: component.role)
        if let existing = componentProcesses[key], existing.process.isRunning {
            if chainFrontendAfterBackend,
               let liveProj = projects.first(where: { $0.id == project.id }),
               let fe = liveProj.frontend, fe.runState != .running {
                startSingleComponentFlow(fe, in: liveProj, openInBrowserWhenReady: openInBrowserWhenReady, chainFrontendAfterBackend: false, portOverride: nil)
            } else if openInBrowserWhenReady {
                let url = URL(string: "http://127.0.0.1:\(existing.port)")!
                NSWorkspace.shared.open(url)
            }
            return
        }

        let targetPort = portOverride ?? component.preferredPort
        if let conflict = ProjectManagerService.detectPortConflict(port: targetPort) {
            pendingConflictProject = project
            pendingConflictRole = component.role
            pendingPortConflict = conflict
            pendingConflictOpenBrowser = openInBrowserWhenReady
            pendingConflictChainFrontend = chainFrontendAfterBackend
            return
        }

        launchComponentProcess(
            component,
            in: project,
            port: targetPort,
            openInBrowserWhenReady: openInBrowserWhenReady,
            chainFrontendAfterBackend: chainFrontendAfterBackend
        )
    }

    public func resolvePortConflictUseFreePort() {
        guard let project = pendingConflictProject,
              let conflict = pendingPortConflict else { return }
        let role = pendingConflictRole ?? (project.frontend?.role ?? .backend)
        let openBrowser = pendingConflictOpenBrowser
        let chainFrontend = pendingConflictChainFrontend
        pendingConflictProject = nil
        pendingConflictRole = nil
        pendingPortConflict = nil
        pendingConflictChainFrontend = false

        let usedManagedPorts = Set(componentProcesses.values.map(\.port))
        let freePort = ProjectManagerService.findAvailablePort(startingAt: conflict.port + 1, excluding: usedManagedPorts)

        guard let comp = (projects.first(where: { $0.id == project.id }) ?? project).component(for: role) else { return }
        launchComponentProcess(
            comp,
            in: project,
            port: freePort,
            openInBrowserWhenReady: openBrowser,
            chainFrontendAfterBackend: chainFrontend
        )
    }

    public func resolvePortConflictByTerminating() {
        guard let project = pendingConflictProject,
              let conflict = pendingPortConflict else { return }
        let role = pendingConflictRole ?? (project.frontend?.role ?? .backend)
        let openBrowser = pendingConflictOpenBrowser
        let chainFrontend = pendingConflictChainFrontend
        pendingConflictProject = nil
        pendingConflictRole = nil
        pendingPortConflict = nil
        pendingConflictChainFrontend = false

        do {
            try PortManagerService.terminateProcess(pid: conflict.pid, processName: conflict.processName, force: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                let liveProj = self.projects.first(where: { $0.id == project.id }) ?? project
                guard let comp = liveProj.component(for: role) else { return }
                self.launchComponentProcess(
                    comp,
                    in: liveProj,
                    port: conflict.port,
                    openInBrowserWhenReady: openBrowser,
                    chainFrontendAfterBackend: chainFrontend
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func launchComponentProcess(
        _ component: ProjectServiceComponent,
        in project: ManagedProject,
        port: Int,
        openInBrowserWhenReady: Bool,
        chainFrontendAfterBackend: Bool
    ) {
        let validDir: URL
        do {
            validDir = try ProjectManagerService.validatePathInsideProjects(component.directoryURL, baseRoot: projectsRoot)
        } catch {
            let msg = ProjectError.componentStartFailed(role: component.role, detail: error.localizedDescription).localizedDescription
            updateComponentState(projectId: project.id, role: component.role, runState: .error, port: nil, pid: nil, startedByOneMac: false, errorText: msg)
            errorMessage = msg
            return
        }

        let launchCommand = ProjectManagerService.applyPortToCommand(
            component.devCommand,
            framework: component.framework,
            port: port
        )

        guard !launchCommand.isEmpty else {
            let msg = ProjectError.noRunnableServer(project.name).localizedDescription
            updateComponentState(projectId: project.id, role: component.role, runState: .error, port: nil, pid: nil, startedByOneMac: false, errorText: msg)
            errorMessage = msg
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", "exec \(launchCommand)"]
        proc.currentDirectoryURL = validDir
        proc.environment = RuntimeEnvironmentService.enrichedEnvironment(extra: [
            "PORT": "\(port)",
            "BROWSER": "none"
        ])
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let key = ProjectManagerService.componentKey(projectId: project.id, role: component.role)
        let rolePrefix = "[\(component.role.displayName)]"
        projectServerLogs[project.id, default: ""] += "\n\(rolePrefix) Starting in \(component.relativePath) on port \(port): \(launchCommand)\n"
        updateComponentState(projectId: project.id, role: component.role, runState: .starting, port: port, pid: nil, startedByOneMac: true, errorText: nil)

        let projectId = project.id
        let role = component.role
        let appendLog: @Sendable (String) -> Void = { [weak self] chunk in
            let prefixedLines = chunk
                .components(separatedBy: .newlines)
                .map { $0.isEmpty ? "" : "\(rolePrefix) \($0)" }
                .joined(separator: "\n")
            Task { @MainActor [weak self] in
                guard let self else { return }
                var log = self.projectServerLogs[projectId, default: ""] + prefixedLines
                if log.count > 80_000 {
                    log = String(log.suffix(60_000))
                }
                self.projectServerLogs[projectId] = log
                if let detected = Self.extractPortFromLog(chunk),
                   let url = URL(string: "http://127.0.0.1:\(detected)") {
                    self.updateComponentLivePort(projectId: projectId, role: role, port: detected, url: url)
                }
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8) { appendLog(text) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8) { appendLog(text) }
        }

        proc.terminationHandler = { [weak self] terminated in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Only clear if this exact Process instance is still registered
                if self.componentProcesses[key]?.process === terminated {
                    self.componentProcesses.removeValue(forKey: key)
                }
                let code = terminated.terminationStatus
                self.projectServerLogs[projectId, default: ""] += "\n\(rolePrefix) Process exited with status \(code)\n"
                let normalExit = (code == 0 || code == 15 || code == 9)
                let tailErr = normalExit ? nil : self.recentLogSnippet(for: projectId, rolePrefix: rolePrefix)
                self.updateComponentState(
                    projectId: projectId,
                    role: role,
                    runState: normalExit ? .stopped : .error,
                    port: nil,
                    pid: nil,
                    startedByOneMac: false,
                    errorText: tailErr
                )
                if !normalExit {
                    self.errorMessage = ProjectError.componentStartFailed(
                        role: role,
                        detail: tailErr ?? "Process exited with code \(code)"
                    ).localizedDescription
                }
            }
        }

        do {
            try proc.run()
            let pid = proc.processIdentifier
            componentProcesses[key] = ManagedServerEntry(
                projectId: project.id,
                role: component.role,
                process: proc,
                port: port,
                pid: pid
            )
            let initialURL = URL(string: "http://127.0.0.1:\(port)")
            updateComponentState(
                projectId: project.id,
                role: component.role,
                runState: .running,
                port: port,
                pid: pid,
                startedByOneMac: true,
                errorText: nil
            )
            updateComponentLivePort(projectId: project.id, role: component.role, port: port, url: initialURL)
            statusMessage = "Started \(project.name) \(component.role.displayName) (PID \(pid)) on port \(port)."

            if chainFrontendAfterBackend {
                waitForBackendThenStartFrontend(
                    projectId: project.id,
                    backendKey: key,
                    backendPid: pid,
                    openInBrowserWhenReady: openInBrowserWhenReady
                )
            } else if openInBrowserWhenReady {
                waitForComponentPortAndOpenBrowser(
                    projectId: project.id,
                    role: component.role,
                    key: key,
                    pid: pid,
                    fallbackPort: port
                )
            }
        } catch {
            let msg = ProjectError.componentStartFailed(role: component.role, detail: error.localizedDescription).localizedDescription
            updateComponentState(projectId: project.id, role: component.role, runState: .error, port: nil, pid: nil, startedByOneMac: false, errorText: msg)
            errorMessage = msg
        }
    }

    private func waitForBackendThenStartFrontend(
        projectId: String,
        backendKey: String,
        backendPid: Int32,
        openInBrowserWhenReady: Bool
    ) {
        Task {
            var backendReady = false
            for attempt in 0..<24 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let entry = self.componentProcesses[backendKey], entry.process.isRunning else {
                    // Backend exited early -> abort, DO NOT launch frontend without backend
                    let rolePrefix = "[Backend]"
                    let detail = self.recentLogSnippet(for: projectId, rolePrefix: rolePrefix)
                        ?? "Backend exited unexpectedly before listening."
                    self.errorMessage = ProjectError.componentStartFailed(role: .backend, detail: detail).localizedDescription
                    return
                }
                let livePorts = PortManagerService.listPorts(includeAllStates: false)
                if let listen = livePorts.first(where: { $0.pid == backendPid && $0.portProtocol == "TCP" && $0.state == "LISTEN" }) {
                    let url = URL(string: "http://127.0.0.1:\(listen.port)")!
                    self.updateComponentLivePort(projectId: projectId, role: .backend, port: listen.port, url: url)
                    backendReady = true
                    break
                }
                if attempt >= 4, let curPort = self.componentProcesses[backendKey]?.port,
                   livePorts.contains(where: { $0.port == curPort && $0.portProtocol == "TCP" && $0.state == "LISTEN" }) {
                    backendReady = true
                    break
                }
            }

            guard let entry = self.componentProcesses[backendKey], entry.process.isRunning else {
                self.errorMessage = ProjectError.componentStartFailed(
                    role: .backend,
                    detail: "Backend is not running; Frontend startup cancelled."
                ).localizedDescription
                return
            }

            if !backendReady {
                // Backend survived startup loop without exiting cleanly or crashing (some TS watchers compile slowly before listening)
                self.statusMessage = "Backend process active (PID \(backendPid)); launching Frontend…"
            }

            guard let liveProject = self.projects.first(where: { $0.id == projectId }),
                  let frontend = liveProject.frontend else {
                return
            }
            self.startSingleComponentFlow(
                frontend,
                in: liveProject,
                openInBrowserWhenReady: openInBrowserWhenReady,
                chainFrontendAfterBackend: false,
                portOverride: nil
            )
        }
    }

    private func waitForComponentPortAndOpenBrowser(
        projectId: String,
        role: ProjectServiceRole,
        key: String,
        pid: Int32,
        fallbackPort: Int
    ) {
        Task {
            for _ in 0..<24 {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let entry = self.componentProcesses[key], entry.process.isRunning else {
                    return
                }
                let livePorts = PortManagerService.listPorts(includeAllStates: false)
                if let match = livePorts.first(where: { $0.pid == pid && $0.portProtocol == "TCP" && $0.state == "LISTEN" }) {
                    let url = URL(string: "http://127.0.0.1:\(match.port)")!
                    self.updateComponentLivePort(projectId: projectId, role: role, port: match.port, url: url)
                    NSWorkspace.shared.open(url)
                    return
                }
                if let compURL = self.projects.first(where: { $0.id == projectId })?.component(for: role)?.liveURL,
                   let p = compURL.port,
                   livePorts.contains(where: { $0.port == p && $0.portProtocol == "TCP" && $0.state == "LISTEN" }) {
                    NSWorkspace.shared.open(compURL)
                    return
                }
            }
            if let entry = self.componentProcesses[key], entry.process.isRunning,
               let fallbackURL = self.projects.first(where: { $0.id == projectId })?.component(for: role)?.liveURL
                    ?? URL(string: "http://127.0.0.1:\(fallbackPort)") {
                NSWorkspace.shared.open(fallbackURL)
            }
        }
    }

    public func stopProject(_ project: ManagedProject) {
        errorMessage = nil
        let live = projects.first(where: { $0.id == project.id }) ?? project
        var stoppedAny = false
        for role in [ProjectServiceRole.frontend, ProjectServiceRole.backend] {
            if let comp = live.component(for: role),
               stopComponentInternal(comp, projectId: live.id) {
                stoppedAny = true
            }
        }
        if stoppedAny {
            statusMessage = "Stopped \(live.name) servers."
        }
    }

    public func stopComponent(_ component: ProjectServiceComponent, in project: ManagedProject) {
        errorMessage = nil
        if stopComponentInternal(component, projectId: project.id) {
            statusMessage = "Stopped \(project.name) \(component.role.displayName)."
        }
    }

    @discardableResult
    private func stopComponentInternal(_ component: ProjectServiceComponent, projectId: String) -> Bool {
        let key = ProjectManagerService.componentKey(projectId: projectId, role: component.role)
        if let managed = componentProcesses[key] {
            ProjectManagerService.terminateManagedProcessTree(rootPid: managed.pid)
            componentProcesses.removeValue(forKey: key)
            updateComponentState(projectId: projectId, role: component.role, runState: .stopped, port: nil, pid: nil, startedByOneMac: false, errorText: nil)
            return true
        }
        if let pid = component.pid, component.startedByOneMac == false {
            do {
                try PortManagerService.terminateProcess(pid: pid, processName: "\(projectId)-\(component.role.rawValue)", force: false)
                updateComponentState(projectId: projectId, role: component.role, runState: .stopped, port: nil, pid: nil, startedByOneMac: false, errorText: nil)
                return true
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
        return false
    }

    public func restartProject(_ project: ManagedProject) {
        stopProject(project)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            let live = self.projects.first(where: { $0.id == project.id }) ?? project
            self.startProject(live, openInBrowserWhenReady: false)
        }
    }

    public func restartComponent(_ component: ProjectServiceComponent, in project: ManagedProject) {
        let savedPort = component.detectedPort ?? component.preferredPort
        _ = stopComponentInternal(component, projectId: project.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            let live = self.projects.first(where: { $0.id == project.id }) ?? project
            guard let refreshedComp = live.component(for: component.role) else { return }
            if refreshedComp.role == .frontend, let be = live.backend, be.runState != .running {
                self.startProject(live, openInBrowserWhenReady: false)
            } else {
                self.startSingleComponentFlow(
                    refreshedComp,
                    in: live,
                    openInBrowserWhenReady: false,
                    chainFrontendAfterBackend: false,
                    portOverride: savedPort
                )
            }
        }
    }

    public func stopAllManagedServers() {
        for (_, entry) in componentProcesses {
            ProjectManagerService.terminateManagedProcessTree(rootPid: entry.pid)
            updateComponentState(projectId: entry.projectId, role: entry.role, runState: .stopped, port: nil, pid: nil, startedByOneMac: false, errorText: nil)
        }
        componentProcesses.removeAll()
        for (_, proc) in terminalProcesses where proc.isRunning {
            proc.terminate()
        }
        terminalProcesses.removeAll()
        terminalPool.stopAll()
    }

    private func updateComponentState(
        projectId: String,
        role: ProjectServiceRole,
        runState: ProjectRunState,
        port: Int?,
        pid: Int32?,
        startedByOneMac: Bool,
        errorText: String?
    ) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        switch role {
        case .backend:
            guard var comp = projects[idx].backend else { return }
            comp.runState = runState
            comp.detectedPort = port
            comp.pid = pid
            comp.startedByOneMac = startedByOneMac
            comp.liveURL = port.flatMap { URL(string: "http://127.0.0.1:\($0)") }
            comp.lastError = errorText
            projects[idx].backend = comp
        case .frontend:
            guard var comp = projects[idx].frontend else { return }
            comp.runState = runState
            comp.detectedPort = port
            comp.pid = pid
            comp.startedByOneMac = startedByOneMac
            comp.liveURL = port.flatMap { URL(string: "http://127.0.0.1:\($0)") }
            comp.lastError = errorText
            projects[idx].frontend = comp
        }
        projects[idx] = ProjectManagerService.synchronizeProjectAggregateState(projects[idx])
    }

    private func updateComponentLivePort(projectId: String, role: ProjectServiceRole, port: Int, url: URL?) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        switch role {
        case .backend:
            projects[idx].backend?.detectedPort = port
            if let url { projects[idx].backend?.liveURL = url }
        case .frontend:
            projects[idx].frontend?.detectedPort = port
            if let url { projects[idx].frontend?.liveURL = url }
        }
        let key = ProjectManagerService.componentKey(projectId: projectId, role: role)
        if var entry = componentProcesses[key] {
            entry.port = port
            componentProcesses[key] = entry
        }
        projects[idx] = ProjectManagerService.synchronizeProjectAggregateState(projects[idx])
    }

    private func recentLogSnippet(for projectId: String, rolePrefix: String) -> String? {
        guard let full = projectServerLogs[projectId] else { return nil }
        let lines = full
            .components(separatedBy: .newlines)
            .filter { $0.contains(rolePrefix) && !$0.contains("Starting in ") && !$0.contains("Process exited") }
            .suffix(4)
            .map { $0.replacingOccurrences(of: "\(rolePrefix) ", with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: " | ")
    }

    private static func extractPortFromLog(_ text: String) -> Int? {
        let pattern = "(?:127\\.0\\.0\\.1|localhost|0\\.0\\.0\\.0|\\[::1?\\]|on port\\s+):?(\\d{2,5})"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        let portStr = ns.substring(with: match.range(at: 1))
        if let port = Int(portStr), port >= 80, port <= 65535 {
            return port
        }
        return nil
    }

    // MARK: - Open in VS Code, Claude, Gemini, Antigravity

    public func openInVSCode(_ project: ManagedProject) {
        errorMessage = nil
        do {
            try ProjectManagerService.openInVSCode(projectURL: project.rootURL)
            statusMessage = "Opened \(project.name) in VS Code."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openInClaude(_ project: ManagedProject) {
        errorMessage = nil
        do {
            try ProjectManagerService.openInClaudeApp(projectURL: project.rootURL)
            statusMessage = "Opened \(project.name) in Claude."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func connectWithGemini(_ project: ManagedProject) {
        errorMessage = nil
        do {
            let gemStatus = try GeminiIntegrationService.connectAndOpenGeminiApp(for: project)
            if let idx = projects.firstIndex(where: { $0.id == project.id }) {
                projects[idx].geminiStatus = gemStatus
            }
            statusMessage = "Opened \(project.name) in Gemini."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openWithAntigravity(_ project: ManagedProject) {
        errorMessage = nil
        do {
            try GeminiIntegrationService.openAntigravityApp(for: project)
            statusMessage = "Opened \(project.name) in Antigravity."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func runTerminalCommand(for project: ManagedProject) {
        let command = (terminalInputs[project.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        terminalInputs[project.id] = ""

        let targetDir = activeComponentDirectory(for: project)
        guard let validDir = try? ProjectManagerService.validatePathInsideProjects(targetDir, baseRoot: projectsRoot) else {
            errorMessage = ProjectError.outsideProjectsDirectory(targetDir.path).localizedDescription
            return
        }

        terminalLogs[project.id, default: ""] += "\n[\(validDir.lastPathComponent)]$ \(command)\n"
        terminalBusyProjects.insert(project.id)

        let projectId = project.id
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-c", command]
        proc.currentDirectoryURL = validDir
        proc.environment = RuntimeEnvironmentService.enrichedEnvironment()
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let appendOutput: @Sendable (String) -> Void = { [weak self] chunk in
            Task { @MainActor [weak self] in
                guard let self else { return }
                var log = self.terminalLogs[projectId, default: ""] + chunk
                if log.count > 60_000 { log = String(log.suffix(45_000)) }
                self.terminalLogs[projectId] = log
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            if let s = String(data: d, encoding: .utf8) { appendOutput(s) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            if let s = String(data: d, encoding: .utf8) { appendOutput(s) }
        }

        proc.terminationHandler = { [weak self] finished in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor [weak self] in
                self?.terminalProcesses.removeValue(forKey: projectId)
                self?.terminalBusyProjects.remove(projectId)
                self?.terminalLogs[projectId, default: ""] += "[exit \(finished.terminationStatus)]\n"
                self?.refreshAll()
            }
        }

        do {
            try proc.run()
            terminalProcesses[project.id] = proc
        } catch {
            terminalBusyProjects.remove(project.id)
            terminalLogs[project.id, default: ""] += "Error: \(error.localizedDescription)\n"
        }
    }

    public func stopTerminalCommand(for project: ManagedProject) {
        if let proc = terminalProcesses[project.id], proc.isRunning {
            ProjectManagerService.terminateManagedProcessTree(rootPid: proc.processIdentifier)
        }
    }

    public func runHealthCheck(for project: ManagedProject) {
        isRunningHealthCheck = true
        let tools = toolchain
        let dbProfs = databaseCoordinator?.profiles ?? []
        Task.detached(priority: .utility) {
            let report = ProjectManagerService.runHealthCheck(for: project, toolchain: tools, dbProfiles: dbProfs)
            await MainActor.run {
                self.healthReport = report
                self.isRunningHealthCheck = false
            }
        }
    }

    // MARK: - Environment (.env) Role-Wise Management

    public func saveEnvChanges(for project: ManagedProject, confirmedOverwrite: Bool = false) {
        let targetURL = envTargetFileURL(for: project, scope: selectedEnvScope)
        do {
            try ProjectManagerService.saveEnvEntries(
                envEntries,
                to: targetURL,
                baseRoot: projectsRoot,
                confirmOverwrite: confirmedOverwrite
            )
            pendingEnvOverwriteConfirmation = false
            activeEnvFileURL = targetURL
            statusMessage = "Saved \(selectedEnvScope.displayName) for \(project.name)."
            refreshAll()
            databaseCoordinator?.refreshAll()
        } catch ProjectError.envAlreadyExists {
            pendingEnvOverwriteConfirmation = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func addEnvVariable() {
        let key = newEnvKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if let idx = envEntries.firstIndex(where: { !$0.isCommentOrBlank && $0.key == key }) {
            envEntries[idx].value = newEnvValue
        } else {
            envEntries.append(ProjectEnvEntry(key: key, value: newEnvValue))
        }
        newEnvKey = ""
        newEnvValue = ""
    }

    public func importEnvFileFromPanel(for project: ManagedProject) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = envDirectoryURL(for: project, scope: selectedEnvScope)
        panel.message = "Select a .env or .env.example file to import into \(selectedEnvScope.displayName)"
        if panel.runModal() == .OK, let url = panel.url {
            importEnvFile(from: url, for: project)
        }
    }

    public func importEnvFile(from sourceURL: URL, for project: ManagedProject) {
        let imported = ProjectManagerService.parseEnvFile(at: sourceURL)
        guard !imported.isEmpty else {
            errorMessage = "Selected .env file is empty or unreadable."
            return
        }
        var merged = envEntries
        for item in imported where !item.isCommentOrBlank {
            if let existingIdx = merged.firstIndex(where: { !$0.isCommentOrBlank && $0.key == item.key }) {
                merged[existingIdx].value = item.value
            } else {
                merged.append(item)
            }
        }
        envEntries = merged
        statusMessage = "Imported \(imported.filter { !$0.isCommentOrBlank }.count) key(s) into \(selectedEnvScope.displayName). Click Save .env to write to disk."
    }

    public func importExampleEnv(for project: ManagedProject) {
        let dir = envDirectoryURL(for: project, scope: selectedEnvScope)
        let exampleURL = dir.appendingPathComponent(".env.example")
        guard FileManager.default.fileExists(atPath: exampleURL.path) else {
            errorMessage = "No .env.example found in \(dir.lastPathComponent)."
            return
        }
        importEnvFile(from: exampleURL, for: project)
    }

    public func confirmDeleteEnvFile(_ url: URL, for project: ManagedProject) {
        pendingDeleteEnvFileURL = nil
        do {
            let valid = try ProjectManagerService.validatePathInsideProjects(url, baseRoot: projectsRoot)
            try FileManager.default.removeItem(at: valid)
            envEntries = []
            statusMessage = "Deleted \(valid.lastPathComponent) from \(selectedEnvScope.displayName)."
            refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Inline Project File Explorer, VS Code Editor & Project Map

    public func openDirectoryInExplorer(_ dirURL: URL, for project: ManagedProject) {
        do {
            let valid = try ProjectFilesService.validateFileInsideProject(dirURL, projectRoot: project.rootURL, baseProjectsRoot: projectsRoot)
            let q = explorerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let nodes: [ProjectFileNode]
            if !q.isEmpty {
                nodes = try ProjectFilesService.listProjectTreeFiles(
                    projectRoot: project.rootURL,
                    baseProjectsRoot: projectsRoot,
                    showIgnored: showHiddenExplorerFiles,
                    searchQuery: q,
                    limit: 250
                )
            } else {
                nodes = try ProjectFilesService.listDirectory(
                    valid,
                    projectRoot: project.rootURL,
                    baseProjectsRoot: projectsRoot,
                    showIgnored: showHiddenExplorerFiles
                )
            }
            currentExplorerDirectory = valid
            explorerNodes = nodes
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func refreshExplorerListing(for project: ManagedProject) {
        openDirectoryInExplorer(currentExplorerDirectory ?? project.rootURL, for: project)
    }

    public func navigateParentDirectoryInExplorer(for project: ManagedProject) {
        guard let current = currentExplorerDirectory else { return }
        let parent = current.deletingLastPathComponent()
        if ProjectManagerService.resolveCanonicalURL(parent).path.count >= ProjectManagerService.resolveCanonicalURL(project.rootURL).path.count {
            openDirectoryInExplorer(parent, for: project)
        }
    }

    public func openFileInEditor(_ node: ProjectFileNode, for project: ManagedProject) {
        if node.isDirectory {
            explorerSearchQuery = ""
            openDirectoryInExplorer(node.url, for: project)
            return
        }
        openFileURLInEditor(node.url, for: project)
    }

    public func openFileURLInEditor(_ fileURL: URL, for project: ManagedProject) {
        do {
            let content = try ProjectFilesService.readTextFile(fileURL, projectRoot: project.rootURL, baseProjectsRoot: projectsRoot)
            let resolved = ProjectManagerService.resolveCanonicalURL(fileURL)
            if !openEditorTabs.contains(where: { ProjectManagerService.resolveCanonicalURL($0) == resolved }) {
                openEditorTabs.append(resolved)
            }
            selectedEditorFileURL = resolved
            editorContent = content
            isEditorDirty = false
            editorCursorLine = 1
            editorCursorColumn = 1
            if filesAndMapMode == .map {
                filesAndMapMode = .split
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func closeEditorTab(_ fileURL: URL, for project: ManagedProject) {
        let resolved = ProjectManagerService.resolveCanonicalURL(fileURL)
        openEditorTabs.removeAll { ProjectManagerService.resolveCanonicalURL($0) == resolved }
        if selectedEditorFileURL.map({ ProjectManagerService.resolveCanonicalURL($0) == resolved }) == true {
            if let next = openEditorTabs.last {
                openFileURLInEditor(next, for: project)
            } else {
                selectedEditorFileURL = nil
                editorContent = ""
                isEditorDirty = false
            }
        }
    }

    public func openCurrentFileInVSCode(for project: ManagedProject) {
        errorMessage = nil
        do {
            if let fileURL = selectedEditorFileURL {
                try ProjectManagerService.openFileInVSCode(
                    fileURL: fileURL,
                    line: editorCursorLine,
                    column: editorCursorColumn,
                    projectRoot: project.rootURL
                )
            } else if let dirURL = currentExplorerDirectory {
                try ProjectManagerService.openInVSCode(projectURL: dirURL)
            } else {
                try ProjectManagerService.openInVSCode(projectURL: project.rootURL)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openNodeInVSCode(_ targetURL: URL, in project: ManagedProject) {
        errorMessage = nil
        do {
            let isDir = (try? targetURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try ProjectManagerService.openInVSCode(projectURL: targetURL)
            } else {
                try ProjectManagerService.openFileInVSCode(fileURL: targetURL, line: 1, column: 1, projectRoot: project.rootURL)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func refreshProjectMap(for project: ManagedProject) {
        let baseRoot = projectsRoot
        Task.detached(priority: .utility) {
            let map = ProjectMapService.buildMap(for: project, baseProjectsRoot: baseRoot)
            await MainActor.run {
                if self.selectedProjectId == project.id {
                    self.projectMap = map
                }
            }
        }
    }

    public func openMapNodeInEditor(_ node: ProjectMapNode, for project: ManagedProject) {
        selectedDetailTab = 1
        if node.isDirectory {
            explorerSearchQuery = ""
            filesAndMapMode = .editor
            openDirectoryInExplorer(node.url, for: project)
        } else {
            openDirectoryInExplorer(node.url.deletingLastPathComponent(), for: project)
            openFileURLInEditor(node.url, for: project)
            filesAndMapMode = .editor
        }
    }

    // MARK: - Dynamic Multi-Terminal Management (Backend, Frontend, Database, Workspace)

    public func ensureDefaultTerminals(for project: ManagedProject) {
        if let existing = terminalTabsByProject[project.id], !existing.isEmpty {
            if activeTerminalTabByProject[project.id] == nil {
                activeTerminalTabByProject[project.id] = existing.first?.id
            }
            return
        }
        var defaults: [ProjectTerminalTab] = []
        if project.backend != nil {
            defaults.append(makeTerminalTab(for: project, target: .backend, index: 1))
        }
        if project.frontend != nil {
            defaults.append(makeTerminalTab(for: project, target: .frontend, index: 1))
        }
        if project.databaseLink != nil || !project.databaseRequirements.isEmpty {
            defaults.append(makeTerminalTab(for: project, target: .database, index: 1))
        }
        if defaults.isEmpty {
            defaults.append(makeTerminalTab(for: project, target: .workspace, index: 1))
        }
        terminalTabsByProject[project.id] = defaults
        activeTerminalTabByProject[project.id] = defaults.first?.id
    }

    @discardableResult
    public func addTerminal(for project: ManagedProject, target: ProjectTerminalTarget) -> ProjectTerminalTab {
        var list = terminalTabsByProject[project.id] ?? []
        let countForTarget = list.filter { $0.target == target }.count + 1
        let tab = makeTerminalTab(for: project, target: target, index: countForTarget)
        list.append(tab)
        terminalTabsByProject[project.id] = list
        activeTerminalTabByProject[project.id] = tab.id
        return tab
    }

    public func closeTerminal(_ tab: ProjectTerminalTab, for project: ManagedProject) {
        terminalPool.removeSession(forKey: tab.sessionKey)
        var list = terminalTabsByProject[project.id] ?? []
        list.removeAll { $0.id == tab.id }
        terminalTabsByProject[project.id] = list
        if activeTerminalTabByProject[project.id] == tab.id {
            activeTerminalTabByProject[project.id] = list.first?.id
        }
    }

    private func makeTerminalTab(for project: ManagedProject, target: ProjectTerminalTarget, index: Int) -> ProjectTerminalTab {
        let dir: URL
        var extraEnv: [String: String] = [:]

        switch target {
        case .workspace:
            dir = project.rootURL
        case .backend:
            dir = project.backend?.directoryURL ?? project.workingURL
        case .frontend:
            dir = project.frontend?.directoryURL ?? project.workingURL
        case .database:
            dir = project.backend?.directoryURL ?? project.workingURL
            if let dbLink = project.databaseLink {
                extraEnv["DB_ENGINE"] = dbLink.engine.rawValue
                extraEnv["DB_HOST"] = dbLink.host
                extraEnv["DB_PORT"] = String(dbLink.port)
                extraEnv["DB_DATABASE"] = dbLink.databaseName
                extraEnv["DB_USERNAME"] = dbLink.username
                if let matchedProfile = databaseCoordinator?.profiles.first(where: { $0.engine == dbLink.engine && $0.port == dbLink.port }),
                   let pw = DatabaseKeychainStore.loadPassword(forProfileId: matchedProfile.id), !pw.isEmpty {
                    extraEnv["MYSQL_PWD"] = pw
                    extraEnv["PGPASSWORD"] = pw
                }
            }
        }

        let id = UUID()
        return ProjectTerminalTab(
            id: id,
            title: "\(target.displayName) #\(index)",
            target: target,
            directory: dir,
            sessionKey: "\(project.id)::\(target.rawValue)::\(id.uuidString)",
            extraEnvironment: extraEnv
        )
    }

    public func saveEditedFile(for project: ManagedProject) {
        guard let fileURL = selectedEditorFileURL else { return }
        do {
            try ProjectFilesService.writeTextFile(editorContent, to: fileURL, projectRoot: project.rootURL, baseProjectsRoot: projectsRoot)
            isEditorDirty = false
            refreshProjectMap(for: project)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func createNewFileInExplorer(for project: ManagedProject) {
        let dir = currentExplorerDirectory ?? project.rootURL
        do {
            let created = try ProjectFilesService.createNewFile(
                named: newFileNameInput,
                inDirectory: dir,
                projectRoot: project.rootURL,
                baseProjectsRoot: projectsRoot
            )
            newFileNameInput = ""
            showCreateFileSheet = false
            openDirectoryInExplorer(dir, for: project)
            let resolved = ProjectManagerService.resolveCanonicalURL(created)
            if !openEditorTabs.contains(resolved) {
                openEditorTabs.append(resolved)
            }
            selectedEditorFileURL = resolved
            editorContent = ""
            isEditorDirty = false
            refreshProjectMap(for: project)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Project Git & GitHub Integration (Branch Switch Keeping Servers Running, Diff, Rollback, Create PR)

    public func refreshProjectGit(for project: ManagedProject) {
        guard project.isGitRepo else {
            projectGitStatus = nil
            projectGitBranches = []
            projectGitCommits = []
            detectedGitOrigin = nil
            return
        }
        Task.detached(priority: .utility) {
            let st = try? LocalGitService.status(at: project.rootURL)
            let brOut = try? LocalGitService.runGit(arguments: ["branch", "--format=%(refname:short)"], in: project.rootURL)
            let branches = brOut?.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) } ?? []
            let commits = (try? LocalGitService.commitGraph(at: project.rootURL, limit: 25)) ?? []
            let origin = LocalGitService.parseOriginOwnerRepo(at: project.rootURL)
            await MainActor.run {
                self.projectGitStatus = st
                self.projectGitBranches = branches
                self.projectGitCommits = commits
                self.detectedGitOrigin = origin
                if let branch = st?.currentBranch, let idx = self.projects.firstIndex(where: { $0.id == project.id }) {
                    self.projects[idx].gitBranch = branch
                }
            }
        }
    }

    public func inspectGitFileDiff(_ relativePath: String, for project: ManagedProject) {
        selectedGitDiffPath = relativePath
        Task.detached(priority: .utility) {
            let diff = (try? LocalGitService.fileDiff(relativePath: relativePath, at: project.rootURL)) ?? ""
            await MainActor.run {
                self.selectedGitDiffText = diff
            }
        }
    }

    public func runLocalGitReview(for project: ManagedProject) {
        Task.detached(priority: .utility) {
            let fullDiff = (try? LocalGitService.diff(at: project.rootURL, staged: false)) ?? ""
            let findings = GitHubAIAssistant.analyzePatchesLocally([(project.name, fullDiff)])
            let st = try? LocalGitService.status(at: project.rootURL)
            let changedCount = st?.changes.count ?? 0
            let summary = findings.isEmpty
                ? "Local review clean across \(changedCount) modified file(s)."
                : "Found \(findings.count) potential issue(s) across \(changedCount) changed file(s)."
            await MainActor.run {
                self.projectGitReviewFindings = findings
                self.projectGitReviewSummary = summary
            }
        }
    }

    public func gitCommitProject(_ project: ManagedProject) {
        let msg = projectCommitMsg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        Task.detached(priority: .utility) {
            do {
                try LocalGitService.stageAll(at: project.rootURL)
                try LocalGitService.commit(message: msg, at: project.rootURL)
                await MainActor.run {
                    self.projectCommitMsg = ""
                    self.statusMessage = "Committed changes in \(project.name)."
                    self.refreshProjectGit(for: project)
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    private func activeGitHubToken() -> String? {
        if let login = githubCoordinator?.activeAccountLogin,
           let token = GitHubKeychainStore.loadAccountToken(for: login),
           !token.isEmpty {
            return token
        }
        return GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount)
    }

    public func gitPushOrPull(_ project: ManagedProject, isPush: Bool) {
        let token = activeGitHubToken()
        Task.detached(priority: .utility) {
            do {
                if isPush {
                    _ = try LocalGitService.push(at: project.rootURL, authToken: token)
                } else {
                    _ = try LocalGitService.pull(at: project.rootURL, authToken: token)
                }
                await MainActor.run {
                    self.statusMessage = "\(isPush ? "Pushed" : "Pulled") \(project.name) successfully."
                    self.refreshProjectGit(for: project)
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    /// Switches Git branch cleanly WITHOUT stopping/closing running Backend or Frontend project servers!
    public func gitCheckoutBranch(_ project: ManagedProject, branch: String, create: Bool) {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let hadRunningServers = (projects.first(where: { $0.id == project.id }) ?? project).runState == .running
        Task.detached(priority: .utility) {
            do {
                try LocalGitService.checkout(branch: trimmed, create: create, at: project.rootURL)
                await MainActor.run {
                    self.projectNewBranch = ""
                    if let idx = self.projects.firstIndex(where: { $0.id == project.id }) {
                        self.projects[idx].gitBranch = trimmed
                    }
                    self.statusMessage = hadRunningServers
                        ? "Switched \(project.name) to branch '\(trimmed)' (running servers kept alive)."
                        : "Switched \(project.name) to branch '\(trimmed)'."
                    self.refreshProjectGit(for: project)
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    public func confirmRollbackCommit(_ commit: GitGraphNode, for project: ManagedProject) {
        pendingRollbackCommit = nil
        Task.detached(priority: .utility) {
            do {
                try LocalGitService.revertCommit(sha: commit.sha, at: project.rootURL)
                await MainActor.run {
                    self.statusMessage = "Rolled back commit \(commit.shortSha) (\(commit.message)) via safe revert."
                    self.refreshProjectGit(for: project)
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    public func createPullRequestForProject(_ project: ManagedProject) {
        guard let origin = detectedGitOrigin else {
            errorMessage = "No GitHub 'origin' remote found for \(project.name)."
            return
        }
        guard let token = activeGitHubToken(), !token.isEmpty else {
            errorMessage = "Sign in to GitHub in the GitHub tab first to create Pull Requests."
            return
        }
        let head = projectGitStatus?.currentBranch ?? project.gitBranch ?? ""
        let base = prBaseBranchInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = prTitleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = prBodyInput
        guard !head.isEmpty, !base.isEmpty, !title.isEmpty else {
            errorMessage = "Title, head branch, and base branch are required."
            return
        }

        isCreatingPR = true
        errorMessage = nil
        Task.detached(priority: .utility) {
            do {
                let api = GitHubAPIClient()
                await api.setToken(token)
                let created = try await api.createPullRequest(
                    owner: origin.owner,
                    repo: origin.repo,
                    title: title,
                    body: body,
                    head: head,
                    base: base
                )
                await MainActor.run {
                    self.isCreatingPR = false
                    self.showCreatePRSheet = false
                    self.prTitleInput = ""
                    self.prBodyInput = ""
                    self.createdPRHTMLURL = created.htmlUrl
                    self.statusMessage = "Created PR #\(created.number): \(created.title)"
                }
            } catch {
                await MainActor.run {
                    self.isCreatingPR = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func cloneGitHubRepoIntoProjects() {
        let url = cloneRepoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        let rawFolder = cloneFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? URL(string: url)?.deletingPathExtension().lastPathComponent ?? "cloned-project"
            : cloneFolderName
        do {
            let validName = try ProjectManagerService.validateProjectName(rawFolder)
            try ProjectManagerService.ensureProjectsRootExists(at: projectsRoot)
            let validRoot = try ProjectManagerService.validatePathInsideProjects(projectsRoot, baseRoot: projectsRoot)
            let dest = validRoot.appendingPathComponent(validName, isDirectory: true)
            _ = try ProjectManagerService.validatePathInsideProjects(dest, baseRoot: validRoot)
            guard !FileManager.default.fileExists(atPath: dest.path) else {
                errorMessage = ProjectError.projectAlreadyExists(validName).localizedDescription
                return
            }
            isCloning = true
            let token = activeGitHubToken()
            Task.detached(priority: .utility) {
                do {
                    _ = try LocalGitService.clone(cloneURL: url, intoParent: validRoot, folderName: validName, authToken: token)
                    await MainActor.run {
                        self.isCloning = false
                        self.showCloneSheet = false
                        self.cloneRepoURL = ""
                        self.cloneFolderName = ""
                        self.statusMessage = "Cloned repository into ~/Projects/\(validName)."
                        self.refreshAll()
                    }
                } catch {
                    await MainActor.run {
                        self.isCloning = false
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Templates & Backups

    public func saveCurrentProjectAsTemplate(_ project: ManagedProject) {
        let name = saveTemplateName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let tmpl = ProjectManagerService.createTemplate(from: project, name: name)
        templates.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        templates.insert(tmpl, at: 0)
        do {
            try ProjectManagerService.saveTemplates(templates)
            saveTemplateName = ""
            showSaveTemplateSheet = false
            statusMessage = "Saved project template '\(name)'."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func applyTemplateToCreateSheet(_ template: ProjectTemplate) {
        createSelectedTemplate = template
        createFramework = template.framework
        createDatabaseOption = template.databaseOption
        showCreateSheet = true
    }

    public func createBackupForProject(_ project: ManagedProject) {
        isRefreshing = true
        let root = projectsRoot
        Task.detached(priority: .utility) {
            do {
                let archive = try ProjectManagerService.createBackup(for: project, baseProjectsRoot: root)
                await MainActor.run {
                    self.isRefreshing = false
                    self.backups = ProjectManagerService.listBackups(for: project.name)
                    self.statusMessage = "Created backup \(archive.archiveURL.lastPathComponent)."
                }
            } catch {
                await MainActor.run {
                    self.isRefreshing = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func confirmRestoreBackup(_ archive: ProjectBackupArchive) {
        pendingRestoreBackup = nil
        isRefreshing = true
        let root = projectsRoot
        Task.detached(priority: .utility) {
            do {
                try ProjectManagerService.restoreBackup(archive, targetProjectsRoot: root)
                await MainActor.run {
                    self.isRefreshing = false
                    self.statusMessage = "Restored \(archive.projectName) from \(archive.archiveURL.lastPathComponent)."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isRefreshing = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Create New Project + Automatic DB Provisioning

    public func createProjectFromWizard() {
        createNeedsDbOverwritePrompt = false
        createOverwritePromptMessage = ""
        errorMessage = nil

        let validName: String
        let validRoot: URL
        let validDestDir: URL
        do {
            try ProjectManagerService.ensureProjectsRootExists(at: projectsRoot)
            validRoot = try ProjectManagerService.validatePathInsideProjects(projectsRoot, baseRoot: projectsRoot)
            validName = try ProjectManagerService.validateProjectName(createName)
            let candidateDest = validRoot.appendingPathComponent(validName, isDirectory: true)
            validDestDir = try ProjectManagerService.validatePathInsideProjects(candidateDest, baseRoot: validRoot)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        guard FileManager.default.isWritableFile(atPath: validRoot.path) else {
            errorMessage = "Permission denied: ~/Projects is not writable."
            return
        }

        if FileManager.default.fileExists(atPath: validDestDir.path) {
            errorMessage = ProjectError.projectAlreadyExists(validName).localizedDescription
            return
        }

        let framework = createFramework
        if framework == .nextjs {
            let pkgRegex = "^[a-z0-9][a-z0-9._-]{0,63}$"
            if validName.range(of: pkgRegex, options: .regularExpression) == nil {
                errorMessage = "Next.js requires lowercase letters, digits, hyphens, or underscores in the project folder name (e.g. my-next-app)."
                return
            }
        }

        let dbOption = (framework == .laravel || framework == .php) ? createDatabaseOption : .none
        let dbProfile = databaseCoordinator?.profile(for: createDbProfileId)
            ?? databaseCoordinator?.profiles.first(where: { $0.engine == dbOption.engineType })
        let runMigrations = (framework == .laravel) && createRunMigrations && dbOption != .none
        let overwriteDb = createConfirmOverwriteDb
        let overwriteEnv = createConfirmOverwriteEnv
        let template = createSelectedTemplate

        isCreatingProject = true
        createProgressLog = "Creating \(framework.displayName) project inside \(validDestDir.path)…\n"

        Task.detached(priority: .utility) {
            var createdNewDirectory = false
            do {
                var startedFormulas = Set<String>()
                var dbName = ""
                var dbPassword = ""
                if let engine = dbOption.engineType {
                    guard let profile = dbProfile else {
                        throw DatabaseOperationError.connectionFailed("No connection profile configured for \(engine.displayName).")
                    }
                    await MainActor.run {
                        self.createProgressLog += "Ensuring \(engine.displayName) service is running…\n"
                    }
                    _ = try DatabaseServiceManager.ensureEngineRunning(engine: engine, startedByOneMac: &startedFormulas)
                    dbName = DatabaseServiceManager.sanitizedDatabaseIdentifier(from: validName)
                    dbPassword = DatabaseKeychainStore.loadPassword(forProfileId: profile.id) ?? ""
                    let exists = try DatabaseServiceManager.databaseExists(name: dbName, profile: profile, password: dbPassword)
                    if exists && !overwriteDb {
                        await MainActor.run {
                            self.isCreatingProject = false
                            self.createNeedsDbOverwritePrompt = true
                            self.createOverwritePromptMessage = "Database '\(dbName)' already exists on \(profile.name). Enable overwrite confirmation to replace it, or choose another project name."
                        }
                        return
                    }
                }

                // Step 2: Create destination folder strictly inside verified ~/Projects FIRST, then execute scaffold commands INSIDE validDestDir
                try Self.createVerifiedProjectDirectory(validDestDir, baseRoot: validRoot)
                createdNewDirectory = true

                try Self.scaffoldProjectFiles(
                    name: validName,
                    destDir: validDestDir,
                    baseRoot: validRoot,
                    framework: framework,
                    template: template,
                    progress: { line in
                        Task { @MainActor in
                            self.createProgressLog += line + "\n"
                        }
                    }
                )

                // Step 3: Provision Database + configure .env + verify connection + run Laravel migrations
                if let engine = dbOption.engineType, let profile = dbProfile {
                    await MainActor.run {
                        self.createProgressLog += "Creating \(engine.displayName) database '\(dbName)'…\n"
                    }
                    try DatabaseServiceManager.createDatabase(
                        name: dbName,
                        profile: profile,
                        overwriteIfExists: overwriteDb,
                        passwordOverride: dbPassword
                    )

                    let envAlreadyExists = FileManager.default.fileExists(atPath: validDestDir.appendingPathComponent(".env").path)
                    try ProjectManagerService.configureDatabaseEnv(
                        at: validDestDir,
                        baseRoot: validRoot,
                        engine: engine,
                        host: profile.host,
                        port: profile.port,
                        databaseName: dbName,
                        username: profile.username,
                        password: dbPassword,
                        confirmOverwriteExistingEnv: envAlreadyExists ? (overwriteEnv || template == nil) : true
                    )

                    if case .failure(let err) = DatabaseServiceManager.testConnection(profile: profile, password: dbPassword) {
                        throw DatabaseOperationError.connectionFailed("Database created, but connection verification failed: \(err.localizedDescription)")
                    }
                    await MainActor.run {
                        self.createProgressLog += "Verified live database connection to '\(dbName)' on \(profile.host):\(profile.port).\n"
                    }

                    if runMigrations {
                        await MainActor.run {
                            self.createProgressLog += "Running `php artisan migrate --force`…\n"
                        }
                        if let phpBin = RuntimeEnvironmentService.resolveExecutable("php") {
                            let migRes = RuntimeEnvironmentService.runCommand(
                                executablePath: phpBin,
                                arguments: ["artisan", "migrate", "--force"],
                                currentDirectory: validDestDir,
                                timeoutSeconds: 90
                            )
                            let migOut = (migRes.stdout + "\n" + migRes.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
                            await MainActor.run {
                                self.createProgressLog += migOut + "\n"
                            }
                            if migRes.exitCode != 0 {
                                throw ProjectError.commandFailed("Laravel migrations failed: \(migOut)")
                            }
                        }
                    }
                }

                await MainActor.run {
                    self.isCreatingProject = false
                    self.showCreateSheet = false
                    self.createName = ""
                    self.createConfirmOverwriteDb = false
                    self.createConfirmOverwriteEnv = false
                    self.createSelectedTemplate = nil
                    self.statusMessage = "Created \(framework.displayName) project '\(validName)' in ~/Projects."
                    self.refreshAll()
                    self.selectedProjectId = validName
                    self.databaseCoordinator?.refreshAll()
                }
            } catch {
                // Clean up only the newly created directory on failure so no broken files are left behind
                if createdNewDirectory {
                    _ = try? ProjectManagerService.validatePathInsideProjects(validDestDir, baseRoot: validRoot)
                    try? FileManager.default.removeItem(at: validDestDir)
                }
                await MainActor.run {
                    self.isCreatingProject = false
                    self.errorMessage = error.localizedDescription
                    self.createProgressLog += "ERROR: \(error.localizedDescription)\n"
                }
            }
        }
    }

    public nonisolated static func createVerifiedProjectDirectory(_ destDir: URL, baseRoot: URL) throws {
        let verifiedRoot = try ProjectManagerService.validatePathInsideProjects(baseRoot, baseRoot: baseRoot)
        let verifiedDest = try ProjectManagerService.validatePathInsideProjects(destDir, baseRoot: verifiedRoot)
        guard !FileManager.default.fileExists(atPath: verifiedDest.path) else {
            throw ProjectError.projectAlreadyExists(verifiedDest.lastPathComponent)
        }
        try FileManager.default.createDirectory(at: verifiedDest, withIntermediateDirectories: false)
        _ = try ProjectManagerService.validatePathInsideProjects(verifiedDest, baseRoot: verifiedRoot)
    }

    public nonisolated static func scaffoldProjectFiles(
        name: String,
        destDir: URL,
        baseRoot: URL,
        framework: ProjectFramework,
        template: ProjectTemplate?,
        progress: @escaping @Sendable (String) -> Void
    ) throws {
        let verifiedDest = try ProjectManagerService.validatePathInsideProjects(destDir, baseRoot: baseRoot)
        let nonInteractiveEnv: [String: String] = [
            "CI": "1",
            "npm_config_yes": "true"
        ]
        let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")

        switch framework {
        case .react:
            guard let npxBin = RuntimeEnvironmentService.resolveExecutable("npx"),
                  let npmBin = RuntimeEnvironmentService.resolveExecutable("npm") else {
                throw ProjectError.missingRuntime("npm / Node.js")
            }
            progress("Scaffolding Vite React inside ~/Projects/\(name)…")
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: npxBin,
                arguments: ["--yes", "create-vite@latest", ".", "--template", "react", "--no-immediate", "--no-interactive", "--overwrite"],
                currentDirectory: verifiedDest,
                extraEnvironment: nonInteractiveEnv,
                timeoutSeconds: 180
            )
            progress(res.stdout)
            if res.exitCode != 0 {
                throw ProjectError.commandFailed(res.stderr.isEmpty ? res.stdout : res.stderr)
            }
            progress("Installing npm dependencies inside ~/Projects/\(name)…")
            let inst = RuntimeEnvironmentService.runCommand(
                executablePath: npmBin,
                arguments: ["install"],
                currentDirectory: verifiedDest,
                extraEnvironment: nonInteractiveEnv,
                timeoutSeconds: 240
            )
            if inst.exitCode != 0 {
                throw ProjectError.commandFailed(inst.stderr.isEmpty ? inst.stdout : inst.stderr)
            }

        case .nextjs:
            guard let npxBin = RuntimeEnvironmentService.resolveExecutable("npx") else {
                throw ProjectError.missingRuntime("npx / Node.js")
            }
            progress("Scaffolding Next.js inside ~/Projects/\(name)…")
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: npxBin,
                arguments: ["--yes", "create-next-app@latest", ".", "--js", "--eslint", "--tailwind", "--app", "--no-src-dir", "--use-npm", "--no-import-alias"],
                currentDirectory: verifiedDest,
                extraEnvironment: nonInteractiveEnv,
                timeoutSeconds: 240
            )
            progress(res.stdout)
            if res.exitCode != 0 {
                throw ProjectError.commandFailed(res.stderr.isEmpty ? res.stdout : res.stderr)
            }

        case .laravel:
            guard let composerBin = RuntimeEnvironmentService.resolveExecutable("composer") else {
                throw ProjectError.missingRuntime("Composer")
            }
            guard RuntimeEnvironmentService.resolveExecutable("php") != nil else {
                throw ProjectError.missingRuntime("PHP")
            }
            progress("Creating Laravel application inside ~/Projects/\(name)…")
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: composerBin,
                arguments: ["create-project", "laravel/laravel", ".", "--no-interaction"],
                currentDirectory: verifiedDest,
                extraEnvironment: nonInteractiveEnv,
                timeoutSeconds: 300
            )
            progress(res.stdout + "\n" + res.stderr)
            if res.exitCode != 0 {
                throw ProjectError.commandFailed(res.stderr.isEmpty ? res.stdout : res.stderr)
            }

        case .php:
            guard RuntimeEnvironmentService.resolveExecutable("php") != nil else {
                throw ProjectError.missingRuntime("PHP")
            }
            progress("Initializing PHP project inside ~/Projects/\(name)…")
            try FileManager.default.createDirectory(at: verifiedDest.appendingPathComponent("public", isDirectory: true), withIntermediateDirectories: true)
            let composerJSON = """
            {
              "name": "onemac/\(slug)",
              "description": "PHP application created by OneMac Project Hub",
              "require": {
                "php": ">=8.1"
              }
            }
            """
            try composerJSON.write(to: verifiedDest.appendingPathComponent("composer.json"), atomically: true, encoding: .utf8)
            let indexPHP = """
            <?php
            $envFile = __DIR__ . '/../.env';
            $env = file_exists($envFile) ? parse_ini_file($envFile) : [];
            $dbStatus = 'Not configured';
            if (!empty($env['DB_DATABASE'])) {
                try {
                    $driver = ($env['DB_CONNECTION'] ?? 'mysql') === 'pgsql' ? 'pgsql' : 'mysql';
                    $dsn = sprintf('%s:host=%s;port=%s;dbname=%s', $driver, $env['DB_HOST'] ?? '127.0.0.1', $env['DB_PORT'] ?? '3306', $env['DB_DATABASE']);
                    $pdo = new PDO($dsn, $env['DB_USERNAME'] ?? 'root', $env['DB_PASSWORD'] ?? '');
                    $dbStatus = 'Connected to ' . htmlspecialchars($env['DB_DATABASE']);
                } catch (Throwable $e) {
                    $dbStatus = 'Connection error: ' . htmlspecialchars($e->getMessage());
                }
            }
            ?><!doctype html>
            <html><head><meta charset="utf-8"><title><?= htmlspecialchars($env['APP_NAME'] ?? 'PHP App') ?></title></head>
            <body style="font-family:-apple-system,sans-serif;padding:40px;background:#0f172a;color:#f8fafc;">
              <h1><?= htmlspecialchars($env['APP_NAME'] ?? 'OneMac PHP Project') ?></h1>
              <p>PHP <?= phpversion() ?> running via OneMac Project Hub.</p>
              <p>Database: <strong><?= $dbStatus ?></strong></p>
            </body></html>
            """
            try indexPHP.write(to: verifiedDest.appendingPathComponent("public/index.php"), atomically: true, encoding: .utf8)

        case .nodejs:
            guard let npmBin = RuntimeEnvironmentService.resolveExecutable("npm") else {
                throw ProjectError.missingRuntime("npm / Node.js")
            }
            let pkgJSON = """
            {
              "name": "\(slug)",
              "version": "1.0.0",
              "scripts": {
                "dev": "node server.js",
                "start": "node server.js"
              }
            }
            """
            try pkgJSON.write(to: verifiedDest.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
            let serverJS = """
            const http = require('http');
            const port = process.env.PORT || 3000;
            const server = http.createServer((req, res) => {
              res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
              res.end('<h1>\(name) running on Node.js</h1><p>Managed by OneMac Project Hub</p>');
            });
            server.listen(port, '127.0.0.1', () => {
              console.log(`Server listening at http://127.0.0.1:${port}`);
            });
            """
            try serverJS.write(to: verifiedDest.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
            _ = RuntimeEnvironmentService.runCommand(
                executablePath: npmBin,
                arguments: ["install"],
                currentDirectory: verifiedDest,
                extraEnvironment: nonInteractiveEnv,
                timeoutSeconds: 60
            )

        case .nestjs:
            guard let npxBin = RuntimeEnvironmentService.resolveExecutable("npx") else {
                throw ProjectError.missingRuntime("npx / Node.js")
            }
            progress("Scaffolding NestJS project inside ~/Projects/\(name)…")
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: npxBin,
                arguments: ["--yes", "@nestjs/cli@latest", "new", slug, "--directory", ".", "--package-manager", "npm", "--no-interactive", "--skip-skills"],
                currentDirectory: verifiedDest,
                extraEnvironment: nonInteractiveEnv,
                timeoutSeconds: 240
            )
            progress(res.stdout)
            if res.exitCode != 0 {
                throw ProjectError.commandFailed(res.stderr.isEmpty ? res.stdout : res.stderr)
            }

        case .python, .staticWeb, .other:
            try "<!doctype html><html><body><h1>\(name)</h1></body></html>\n"
                .write(to: verifiedDest.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        }

        if let template, !template.envTemplateKeys.isEmpty {
            let envURL = verifiedDest.appendingPathComponent(".env")
            var entries: [ProjectEnvEntry] = FileManager.default.fileExists(atPath: envURL.path)
                ? ProjectManagerService.parseEnvFile(at: envURL)
                : []
            let existingKeys = Set(entries.filter { !$0.isCommentOrBlank }.map(\.key))
            for (k, v) in template.envTemplateKeys.sorted(by: { $0.key < $1.key }) where !existingKeys.contains(k) {
                entries.append(ProjectEnvEntry(key: k, value: v))
            }
            if !entries.isEmpty {
                let text = ProjectManagerService.serializeEnvEntries(entries)
                try text.write(to: envURL, atomically: true, encoding: .utf8)
            }
        }
    }
}
