import Foundation

public enum DatabaseEngineType: String, CaseIterable, Codable, Identifiable, Sendable {
    case mysql
    case mariadb
    case postgresql

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mysql: return "MySQL"
        case .mariadb: return "MariaDB"
        case .postgresql: return "PostgreSQL"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .mysql, .mariadb: return 3306
        case .postgresql: return 5432
        }
    }

    public var defaultUsername: String {
        switch self {
        case .mysql, .mariadb: return "root"
        case .postgresql: return NSUserName()
        }
    }

    public var laravelConnectionName: String {
        switch self {
        case .mysql: return "mysql"
        case .mariadb: return "mariadb"
        case .postgresql: return "pgsql"
        }
    }
}

public struct DatabaseConnectionProfile: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var engine: DatabaseEngineType
    public var host: String
    public var port: Int
    public var username: String

    public init(
        id: String,
        name: String,
        engine: DatabaseEngineType,
        host: String = "127.0.0.1",
        port: Int,
        username: String
    ) {
        self.id = id
        self.name = name
        self.engine = engine
        self.host = host
        self.port = port
        self.username = username
    }
}

public struct DatabaseServiceStatus: Identifiable, Equatable, Sendable {
    public let id: String
    public let engine: DatabaseEngineType
    public let formulaName: String
    public let displayName: String
    public let port: Int
    public let isInstalled: Bool
    public let isRunning: Bool
    public let pid: Int32?
    public let version: String?
    public let startedByOneMac: Bool

    public init(
        id: String,
        engine: DatabaseEngineType,
        formulaName: String,
        displayName: String,
        port: Int,
        isInstalled: Bool,
        isRunning: Bool,
        pid: Int32?,
        version: String?,
        startedByOneMac: Bool
    ) {
        self.id = id
        self.engine = engine
        self.formulaName = formulaName
        self.displayName = displayName
        self.port = port
        self.isInstalled = isInstalled
        self.isRunning = isRunning
        self.pid = pid
        self.version = version
        self.startedByOneMac = startedByOneMac
    }
}

public struct ManagedDatabase: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let engine: DatabaseEngineType
    public let profileId: String
    public let sizeBytes: Int64
    public let tableCount: Int
    public let isConnected: Bool
    public let connectedProjects: [String]
    public let statusError: String?

    public init(
        name: String,
        engine: DatabaseEngineType,
        profileId: String,
        sizeBytes: Int64,
        tableCount: Int,
        isConnected: Bool,
        connectedProjects: [String] = [],
        statusError: String? = nil
    ) {
        self.id = "\(profileId)::\(name)"
        self.name = name
        self.engine = engine
        self.profileId = profileId
        self.sizeBytes = sizeBytes
        self.tableCount = tableCount
        self.isConnected = isConnected
        self.connectedProjects = connectedProjects
        self.statusError = statusError
    }
}

public struct DatabaseTableSummary: Identifiable, Codable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let rowCount: Int
    public let sizeBytes: Int64
    public let engineOrType: String

    public init(name: String, rowCount: Int, sizeBytes: Int64, engineOrType: String) {
        self.name = name
        self.rowCount = rowCount
        self.sizeBytes = sizeBytes
        self.engineOrType = engineOrType
    }
}

public struct DatabaseColumnInfo: Identifiable, Codable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let dataType: String
    public let isNullable: Bool
    public let isPrimaryKey: Bool
    public let defaultValue: String?
    public let extra: String

    public init(name: String, dataType: String, isNullable: Bool, isPrimaryKey: Bool, defaultValue: String?, extra: String) {
        self.name = name
        self.dataType = dataType
        self.isNullable = isNullable
        self.isPrimaryKey = isPrimaryKey
        self.defaultValue = defaultValue
        self.extra = extra
    }
}

public struct DatabaseIndexInfo: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(name)-\(columns.joined(separator: ","))" }
    public let name: String
    public let columns: [String]
    public let isUnique: Bool
    public let isPrimary: Bool
    public let indexType: String

    public init(name: String, columns: [String], isUnique: Bool, isPrimary: Bool, indexType: String) {
        self.name = name
        self.columns = columns
        self.isUnique = isUnique
        self.isPrimary = isPrimary
        self.indexType = indexType
    }
}

public struct DatabaseForeignKeyInfo: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(constraintName)-\(columnName)" }
    public let constraintName: String
    public let columnName: String
    public let referencedTable: String
    public let referencedColumn: String

    public init(constraintName: String, columnName: String, referencedTable: String, referencedColumn: String) {
        self.constraintName = constraintName
        self.columnName = columnName
        self.referencedTable = referencedTable
        self.referencedColumn = referencedColumn
    }
}

public struct DatabaseTableRecordsPage: Codable, Equatable, Sendable {
    public let columns: [String]
    public let rows: [[String?]]
    public let totalRows: Int
    public let page: Int
    public let pageSize: Int

    public init(columns: [String], rows: [[String?]], totalRows: Int, page: Int, pageSize: Int) {
        self.columns = columns
        self.rows = rows
        self.totalRows = totalRows
        self.page = page
        self.pageSize = pageSize
    }
}

public struct DatabaseSchemaDetails: Codable, Sendable {
    public let database: ManagedDatabase
    public let tables: [DatabaseTableSummary]
    public let selectedTable: String?
    public let columns: [DatabaseColumnInfo]
    public let indexes: [DatabaseIndexInfo]
    public let foreignKeys: [DatabaseForeignKeyInfo]
    public let recordsPage: DatabaseTableRecordsPage

    public init(
        database: ManagedDatabase,
        tables: [DatabaseTableSummary],
        selectedTable: String?,
        columns: [DatabaseColumnInfo],
        indexes: [DatabaseIndexInfo],
        foreignKeys: [DatabaseForeignKeyInfo],
        recordsPage: DatabaseTableRecordsPage
    ) {
        self.database = database
        self.tables = tables
        self.selectedTable = selectedTable
        self.columns = columns
        self.indexes = indexes
        self.foreignKeys = foreignKeys
        self.recordsPage = recordsPage
    }
}

public enum DatabaseOperationError: Error, LocalizedError, Equatable {
    case invalidIdentifier(String)
    case systemDatabaseProtected(String)
    case databaseInUseByProjects(name: String, projects: [String])
    case databaseAlreadyExists(String)
    case connectionFailed(String)
    case cliNotInstalled(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidIdentifier(let name):
            return "Invalid SQL identifier '\(name)'. Use letters, digits, underscores, or hyphens (1–64 characters)."
        case .systemDatabaseProtected(let name):
            return "Blocked: '\(name)' is a protected system database."
        case .databaseInUseByProjects(let name, let projects):
            return "Cannot delete '\(name)': currently used by \(projects.joined(separator: ", "))."
        case .databaseAlreadyExists(let name):
            return "Database '\(name)' already exists."
        case .connectionFailed(let reason):
            return reason
        case .cliNotInstalled(let tool):
            return "\(tool) CLI is not installed on this Mac."
        case .commandFailed(let msg):
            return msg
        }
    }
}
