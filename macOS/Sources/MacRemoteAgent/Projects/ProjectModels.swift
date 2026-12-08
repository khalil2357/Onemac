import Foundation

public enum ProjectFramework: String, CaseIterable, Codable, Identifiable, Sendable {
    case react
    case nextjs
    case laravel
    case php
    case nodejs
    case nestjs
    case python
    case staticWeb
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .react: return "React"
        case .nextjs: return "Next.js"
        case .laravel: return "Laravel"
        case .php: return "PHP"
        case .nodejs: return "Node.js"
        case .nestjs: return "NestJS"
        case .python: return "Python"
        case .staticWeb: return "Static Web"
        case .other: return "Other"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .react: return 5173
        case .nextjs, .nodejs, .nestjs: return 3000
        case .laravel: return 8000
        case .php: return 8080
        case .python: return 8000
        case .staticWeb: return 8080
        case .other: return 3000
        }
    }

    public static var creatableFrameworks: [ProjectFramework] {
        [.react, .nextjs, .laravel, .php, .nodejs, .nestjs]
    }
}

public enum ProjectDatabaseOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case mysql
    case mariadb
    case postgresql

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .mysql: return "MySQL"
        case .mariadb: return "MariaDB"
        case .postgresql: return "PostgreSQL"
        }
    }

    public var engineType: DatabaseEngineType? {
        switch self {
        case .none: return nil
        case .mysql: return .mysql
        case .mariadb: return .mariadb
        case .postgresql: return .postgresql
        }
    }
}

public enum ProjectRunState: String, Sendable, Equatable {
    case stopped
    case starting
    case running
    case error

    public var label: String {
        switch self {
        case .stopped: return "Stopped"
        case .starting: return "Starting…"
        case .running: return "Running"
        case .error: return "Error"
        }
    }
}

public struct ProjectPortConflict: Equatable, Sendable {
    public let port: Int
    public let pid: Int32
    public let processName: String
    public let applicationName: String
    public let isProtected: Bool

    public init(port: Int, pid: Int32, processName: String, applicationName: String, isProtected: Bool) {
        self.port = port
        self.pid = pid
        self.processName = processName
        self.applicationName = applicationName
        self.isProtected = isProtected
    }
}

public struct EnvDatabaseLink: Equatable, Codable, Sendable {
    public let engine: DatabaseEngineType
    public let host: String
    public let port: Int
    public let databaseName: String
    public let username: String

    public init(engine: DatabaseEngineType, host: String, port: Int, databaseName: String, username: String) {
        self.engine = engine
        self.host = host
        self.port = port
        self.databaseName = databaseName
        self.username = username
    }
}

public struct ProjectHealthIssue: Identifiable, Equatable, Sendable {
    public enum Severity: String, Sendable {
        case error
        case warning
        case ok
    }

    public let id = UUID()
    public let severity: Severity
    public let title: String
    public let detail: String

    public init(severity: Severity, title: String, detail: String) {
        self.severity = severity
        self.title = title
        self.detail = detail
    }
}

public struct ProjectHealthReport: Equatable, Sendable {
    public let checkedAt: Date
    public let hasDependencies: Bool
    public let hasEnvFile: Bool
    public let issues: [ProjectHealthIssue]

    public var errorCount: Int { issues.filter { $0.severity == .error }.count }
    public var warningCount: Int { issues.filter { $0.severity == .warning }.count }

    public init(checkedAt: Date = Date(), hasDependencies: Bool, hasEnvFile: Bool, issues: [ProjectHealthIssue]) {
        self.checkedAt = checkedAt
        self.hasDependencies = hasDependencies
        self.hasEnvFile = hasEnvFile
        self.issues = issues
    }
}

public struct ProjectEnvEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var key: String
    public var value: String
    public let isCommentOrBlank: Bool
    public let rawLine: String

    public init(id: UUID = UUID(), key: String, value: String, isCommentOrBlank: Bool = false, rawLine: String = "") {
        self.id = id
        self.key = key
        self.value = value
        self.isCommentOrBlank = isCommentOrBlank
        self.rawLine = rawLine
    }
}

public struct ProjectTemplate: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var framework: ProjectFramework
    public var devCommand: String
    public var defaultPort: Int
    public var databaseOption: ProjectDatabaseOption
    public var envTemplateKeys: [String: String]
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        framework: ProjectFramework,
        devCommand: String,
        defaultPort: Int,
        databaseOption: ProjectDatabaseOption,
        envTemplateKeys: [String: String],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.framework = framework
        self.devCommand = devCommand
        self.defaultPort = defaultPort
        self.databaseOption = databaseOption
        self.envTemplateKeys = envTemplateKeys
        self.createdAt = createdAt
    }
}

public struct ProjectBackupArchive: Identifiable, Equatable, Sendable {
    public var id: String { archiveURL.path }
    public let projectName: String
    public let archiveURL: URL
    public let createdAt: Date
    public let sizeBytes: Int64

    public init(projectName: String, archiveURL: URL, createdAt: Date, sizeBytes: Int64) {
        self.projectName = projectName
        self.archiveURL = archiveURL
        self.createdAt = createdAt
        self.sizeBytes = sizeBytes
    }
}

public enum ProjectServiceRole: String, CaseIterable, Codable, Identifiable, Sendable {
    case backend
    case frontend

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .backend: return "Backend"
        case .frontend: return "Frontend"
        }
    }
}

public struct ProjectServiceComponent: Identifiable, Equatable, Sendable {
    public var id: String { role.rawValue }
    public let role: ProjectServiceRole
    public let framework: ProjectFramework
    public let directoryURL: URL
    public let relativePath: String
    public let entryPoint: String?
    public let devCommand: String
    public let preferredPort: Int
    public var detectedPort: Int?
    public var liveURL: URL?
    public var runState: ProjectRunState
    public var pid: Int32?
    public var startedByOneMac: Bool
    public var hasDependencies: Bool
    public var hasEnvFile: Bool
    public var lastError: String?

    public init(
        role: ProjectServiceRole,
        framework: ProjectFramework,
        directoryURL: URL,
        relativePath: String,
        entryPoint: String? = nil,
        devCommand: String,
        preferredPort: Int,
        detectedPort: Int? = nil,
        liveURL: URL? = nil,
        runState: ProjectRunState = .stopped,
        pid: Int32? = nil,
        startedByOneMac: Bool = false,
        hasDependencies: Bool = true,
        hasEnvFile: Bool = false,
        lastError: String? = nil
    ) {
        self.role = role
        self.framework = framework
        self.directoryURL = directoryURL
        self.relativePath = relativePath
        self.entryPoint = entryPoint
        self.devCommand = devCommand
        self.preferredPort = preferredPort
        self.detectedPort = detectedPort
        self.liveURL = liveURL
        self.runState = runState
        self.pid = pid
        self.startedByOneMac = startedByOneMac
        self.hasDependencies = hasDependencies
        self.hasEnvFile = hasEnvFile
        self.lastError = lastError
    }
}

public struct GeminiSessionSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let workspacePath: String
    public let lastModifiedAt: String

    public init(id: String, title: String, workspacePath: String, lastModifiedAt: String) {
        self.id = id
        self.title = title
        self.workspacePath = workspacePath
        self.lastModifiedAt = lastModifiedAt
    }
}

public struct GeminiProjectStatus: Equatable, Sendable {
    public let isGeminiAppInstalled: Bool
    public let isAgyInstalled: Bool
    public let isRegisteredGlobally: Bool
    public let projectSessions: [GeminiSessionSummary]
    public let globalSessionCount: Int
    public let globalBrainCount: Int
    public let globalStorageRoot: String

    public var projectSessionCount: Int { projectSessions.count }

    public init(
        isGeminiAppInstalled: Bool,
        isAgyInstalled: Bool,
        isRegisteredGlobally: Bool,
        projectSessions: [GeminiSessionSummary],
        globalSessionCount: Int,
        globalBrainCount: Int,
        globalStorageRoot: String
    ) {
        self.isGeminiAppInstalled = isGeminiAppInstalled
        self.isAgyInstalled = isAgyInstalled
        self.isRegisteredGlobally = isRegisteredGlobally
        self.projectSessions = projectSessions
        self.globalSessionCount = globalSessionCount
        self.globalBrainCount = globalBrainCount
        self.globalStorageRoot = globalStorageRoot
    }
}

public struct ManagedProject: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let rootURL: URL
    public let workingURL: URL
    public let framework: ProjectFramework
    public let devCommand: String
    public let preferredPort: Int
    public var detectedPort: Int?
    public var liveURL: URL?
    public var runState: ProjectRunState
    public var pid: Int32?
    public var startedByOneMac: Bool
    public let isGitRepo: Bool
    public var gitBranch: String?
    public var databaseLink: EnvDatabaseLink?
    public var databaseRequirements: [String]
    public var hasEnvFile: Bool
    public var hasDependencies: Bool
    public var backend: ProjectServiceComponent?
    public var frontend: ProjectServiceComponent?
    public var hasRunnableServer: Bool
    public var geminiStatus: GeminiProjectStatus?

    public var isUnifiedFullStack: Bool {
        backend != nil && frontend != nil
    }

    public var components: [ProjectServiceComponent] {
        [backend, frontend].compactMap { $0 }
    }

    public func component(for role: ProjectServiceRole) -> ProjectServiceComponent? {
        switch role {
        case .backend: return backend
        case .frontend: return frontend
        }
    }

    public func matchesFrameworkFilter(_ filter: ProjectFramework) -> Bool {
        framework == filter || frontend?.framework == filter || backend?.framework == filter
    }

    public init(
        id: String,
        name: String,
        rootURL: URL,
        workingURL: URL,
        framework: ProjectFramework,
        devCommand: String,
        preferredPort: Int,
        detectedPort: Int? = nil,
        liveURL: URL? = nil,
        runState: ProjectRunState = .stopped,
        pid: Int32? = nil,
        startedByOneMac: Bool = false,
        isGitRepo: Bool = false,
        gitBranch: String? = nil,
        databaseLink: EnvDatabaseLink? = nil,
        databaseRequirements: [String] = [],
        hasEnvFile: Bool = false,
        hasDependencies: Bool = true,
        backend: ProjectServiceComponent? = nil,
        frontend: ProjectServiceComponent? = nil,
        hasRunnableServer: Bool = true,
        geminiStatus: GeminiProjectStatus? = nil
    ) {
        self.id = id
        self.name = name
        self.rootURL = rootURL
        self.workingURL = workingURL
        self.framework = framework
        self.devCommand = devCommand
        self.preferredPort = preferredPort
        self.detectedPort = detectedPort
        self.liveURL = liveURL
        self.runState = runState
        self.pid = pid
        self.startedByOneMac = startedByOneMac
        self.isGitRepo = isGitRepo
        self.gitBranch = gitBranch
        self.databaseLink = databaseLink
        self.databaseRequirements = databaseRequirements
        self.hasEnvFile = hasEnvFile
        self.hasDependencies = hasDependencies
        self.backend = backend
        self.frontend = frontend
        self.hasRunnableServer = hasRunnableServer
        self.geminiStatus = geminiStatus
    }
}

public enum ProjectError: Error, LocalizedError, Equatable {
    case outsideProjectsDirectory(String)
    case invalidProjectName(String)
    case projectAlreadyExists(String)
    case missingRuntime(String)
    case envAlreadyExists(String)
    case noRunnableServer(String)
    case componentStartFailed(role: ProjectServiceRole, detail: String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .outsideProjectsDirectory(let path):
            return "Blocked: \(path) is outside ~/Projects."
        case .invalidProjectName(let name):
            return "Invalid project name '\(name)'. Use letters, digits, hyphens, underscores, or spaces without path separators."
        case .projectAlreadyExists(let name):
            return "Project '\(name)' already exists in ~/Projects."
        case .missingRuntime(let tool):
            return "\(tool) is not installed on this Mac."
        case .envAlreadyExists(let path):
            return ".env already exists at \(path). Confirm overwrite before replacing it."
        case .noRunnableServer(let name):
            return "No runnable frontend or backend server detected for '\(name)'. Configure package scripts or an entry file instead of serving a directory listing."
        case .componentStartFailed(let role, let detail):
            return "\(role.displayName) failed to start: \(detail)"
        case .commandFailed(let msg):
            return msg
        }
    }
}
