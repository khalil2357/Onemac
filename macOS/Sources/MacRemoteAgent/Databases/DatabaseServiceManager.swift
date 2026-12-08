import Foundation
import Darwin

public enum DatabaseServiceManager {
    private static let fieldSeparator = "\u{1F}"
    private static let systemDatabases: Set<String> = [
        "information_schema",
        "mysql",
        "performance_schema",
        "sys",
        "postgres",
        "template0",
        "template1"
    ]

    // MARK: - Identifiers & Protection

    public static func isSystemDatabase(_ name: String) -> Bool {
        systemDatabases.contains(name.lowercased())
    }

    public static func validateIdentifier(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else {
            throw DatabaseOperationError.invalidIdentifier(raw)
        }
        let pattern = "^[A-Za-z_][A-Za-z0-9_$-]{0,63}$"
        guard trimmed.range(of: pattern, options: .regularExpression) != nil else {
            throw DatabaseOperationError.invalidIdentifier(raw)
        }
        return trimmed
    }

    public static func sanitizedDatabaseIdentifier(from projectName: String) -> String {
        let lowered = projectName.lowercased()
        var chars = lowered.map { ch -> Character in
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_" {
                return ch
            }
            return "_"
        }
        while chars.count > 1 && chars.contains("__") {
            let collapsed = String(chars).replacingOccurrences(of: "__", with: "_")
            chars = Array(collapsed)
        }
        var cleaned = String(chars).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if cleaned.isEmpty {
            cleaned = "app_db"
        }
        if let first = cleaned.first, first >= "0" && first <= "9" {
            cleaned = "db_" + cleaned
        }
        return String(cleaned.prefix(64))
    }

    private static func quoteMySQL(_ id: String) -> String {
        "`" + id.replacingOccurrences(of: "`", with: "``") + "`"
    }

    private static func quotePG(_ id: String) -> String {
        "\"" + id.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func escapeSQLLiteral(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "''")
    }

    // MARK: - Engine & Service Discovery

    public static func detectDatabaseServices(startedByOneMac: Set<String> = []) -> [DatabaseServiceStatus] {
        var brewStatuses: [String: (status: String, plist: String)] = [:]
        if let brewPath = RuntimeEnvironmentService.resolveExecutable("brew") {
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: brewPath,
                arguments: ["services", "list"],
                timeoutSeconds: 8
            )
            for line in res.stdout.split(whereSeparator: \.isNewline).dropFirst() {
                let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
                guard parts.count >= 2 else { continue }
                let formula = parts[0]
                let state = parts[1].lowercased()
                brewStatuses[formula] = (state, parts.dropFirst(2).joined(separator: " "))
            }
        }

        let listening = PortManagerService.listPorts(includeAllStates: false)
        var discovered: [DatabaseServiceStatus] = []

        // MySQL
        let mysqlFormula = brewStatuses.keys.first(where: { $0 == "mysql" || $0.hasPrefix("mysql@") }) ?? "mysql"
        let mysqlCli = RuntimeEnvironmentService.resolveExecutable("mysql")
        let mysqlInstalled = mysqlCli != nil || brewStatuses[mysqlFormula] != nil
        let mysqlProc = listening.first(where: { $0.processName.lowercased() == "mysqld" && $0.port != 33060 })
        let mysqlVersion = mysqlCli.flatMap { path in
            RuntimeEnvironmentService.runCommand(executablePath: path, arguments: ["--version"], timeoutSeconds: 3)
                .stdout.split(whereSeparator: \.isNewline).first.map(String.init)
        }
        let mysqlRunning = mysqlProc != nil || (brewStatuses[mysqlFormula]?.status == "started")
        if mysqlInstalled || mysqlRunning {
            discovered.append(DatabaseServiceStatus(
                id: "svc-mysql",
                engine: .mysql,
                formulaName: mysqlFormula,
                displayName: "MySQL",
                port: mysqlProc?.port ?? 3306,
                isInstalled: mysqlInstalled,
                isRunning: mysqlRunning,
                pid: mysqlProc?.pid,
                version: mysqlVersion,
                startedByOneMac: startedByOneMac.contains(mysqlFormula)
            ))
        }

        // MariaDB
        let mariaFormula = brewStatuses.keys.first(where: { $0 == "mariadb" || $0.hasPrefix("mariadb@") }) ?? "mariadb"
        let mariaCli = RuntimeEnvironmentService.resolveExecutable("mariadb")
        let mariaInstalled = mariaCli != nil || brewStatuses[mariaFormula] != nil
        let mariaProc = listening.first(where: { $0.processName.lowercased() == "mariadbd" })
        let mariaVersion = mariaCli.flatMap { path in
            RuntimeEnvironmentService.runCommand(executablePath: path, arguments: ["--version"], timeoutSeconds: 3)
                .stdout.split(whereSeparator: \.isNewline).first.map(String.init)
        }
        let mariaRunning = mariaProc != nil || (brewStatuses[mariaFormula]?.status == "started")
        if mariaInstalled || mariaRunning {
            discovered.append(DatabaseServiceStatus(
                id: "svc-mariadb",
                engine: .mariadb,
                formulaName: mariaFormula,
                displayName: "MariaDB",
                port: mariaProc?.port ?? 3306,
                isInstalled: mariaInstalled,
                isRunning: mariaRunning,
                pid: mariaProc?.pid,
                version: mariaVersion,
                startedByOneMac: startedByOneMac.contains(mariaFormula)
            ))
        }

        // PostgreSQL (handles multiple installed/running versions e.g. @15 & @18)
        let pgFormulas = brewStatuses.keys
            .filter { $0 == "postgresql" || $0.hasPrefix("postgresql@") }
            .sorted()
        let pgCli = RuntimeEnvironmentService.resolveExecutable("psql")
        let pgVersion = pgCli.flatMap { path in
            RuntimeEnvironmentService.runCommand(executablePath: path, arguments: ["--version"], timeoutSeconds: 3)
                .stdout.split(whereSeparator: \.isNewline).first.map(String.init)
        }
        let pgPorts = listening.filter { $0.processName.lowercased() == "postgres" }

        if pgFormulas.isEmpty {
            let firstPgPort = pgPorts.first
            discovered.append(DatabaseServiceStatus(
                id: "svc-postgresql",
                engine: .postgresql,
                formulaName: "postgresql",
                displayName: "PostgreSQL",
                port: firstPgPort?.port ?? 5432,
                isInstalled: pgCli != nil,
                isRunning: firstPgPort != nil,
                pid: firstPgPort?.pid,
                version: pgVersion,
                startedByOneMac: startedByOneMac.contains("postgresql")
            ))
        } else {
            for (idx, formula) in pgFormulas.enumerated() {
                let matchingProc = pgPorts.first(where: { entry in
                    (entry.executablePath?.contains(formula) == true) ||
                    (processCommandLine(pid: entry.pid)?.contains(formula) == true)
                }) ?? (idx < pgPorts.count ? pgPorts[idx] : nil)

                let isStarted = (brewStatuses[formula]?.status == "started") || matchingProc != nil
                let fallbackPort = matchingProc?.port ?? (5432 + idx)
                discovered.append(DatabaseServiceStatus(
                    id: "svc-\(formula)",
                    engine: .postgresql,
                    formulaName: formula,
                    displayName: formula.replacingOccurrences(of: "postgresql@", with: "PostgreSQL "),
                    port: fallbackPort,
                    isInstalled: true,
                    isRunning: isStarted,
                    pid: matchingProc?.pid,
                    version: pgVersion,
                    startedByOneMac: startedByOneMac.contains(formula)
                ))
            }
        }

        return discovered
    }

    private static func processCommandLine(pid: Int32) -> String? {
        let res = RuntimeEnvironmentService.runCommand(
            executablePath: "/bin/ps",
            arguments: ["-p", "\(pid)", "-o", "command="],
            timeoutSeconds: 2
        )
        let text = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public static func controlService(
        _ service: DatabaseServiceStatus,
        action: String // "start", "stop", "restart"
    ) throws {
        guard service.isInstalled else {
            throw DatabaseOperationError.cliNotInstalled(service.displayName)
        }
        guard let brewPath = RuntimeEnvironmentService.resolveExecutable("brew") else {
            throw DatabaseOperationError.commandFailed("Homebrew is required to \(action) \(service.displayName) service automatically.")
        }

        // MySQL & MariaDB share TCP port 3306 by default; stop conflicting sibling only isn't automatic unless user knows.
        let res = RuntimeEnvironmentService.runCommand(
            executablePath: brewPath,
            arguments: ["services", action, service.formulaName],
            timeoutSeconds: 30
        )
        if res.exitCode != 0 {
            let msg = res.stderr.isEmpty ? res.stdout : res.stderr
            throw DatabaseOperationError.commandFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        Thread.sleep(forTimeInterval: action == "stop" ? 0.8 : 1.5)
    }

    public static func ensureEngineRunning(engine: DatabaseEngineType, startedByOneMac: inout Set<String>) throws -> DatabaseServiceStatus {
        let services = detectDatabaseServices(startedByOneMac: startedByOneMac)
        let matching = services.filter { $0.engine == engine }
        if let alreadyRunning = matching.first(where: \.isRunning) {
            return alreadyRunning
        }
        guard let candidate = matching.first(where: \.isInstalled) ?? matching.first else {
            throw DatabaseOperationError.cliNotInstalled(engine.displayName)
        }
        // If starting MariaDB when MySQL holds port 3306 (or vice versa), stop conflict guard
        if (engine == .mariadb || engine == .mysql),
           let sibling = services.first(where: { ($0.engine == .mysql || $0.engine == .mariadb) && $0.engine != engine && $0.isRunning && $0.port == candidate.port }) {
            throw DatabaseOperationError.commandFailed(
                "\(sibling.displayName) is already listening on port \(sibling.port). Stop \(sibling.displayName) in Database Management first or configure a separate port."
            )
        }
        try controlService(candidate, action: "start")
        startedByOneMac.insert(candidate.formulaName)
        let updated = detectDatabaseServices(startedByOneMac: startedByOneMac).first(where: { $0.id == candidate.id })
        return updated ?? candidate
    }

    // MARK: - Connection Verification & Listing

    public static func testConnection(profile: DatabaseConnectionProfile, password: String?) -> Result<Void, Error> {
        do {
            switch profile.engine {
            case .mysql, .mariadb:
                _ = try runMySQLQuery(profile: profile, database: nil, sql: "SELECT 1;", includeHeaders: false, passwordOverride: password)
            case .postgresql:
                _ = try runPostgresQuery(profile: profile, database: "postgres", sql: "SELECT 1;", includeHeaders: false, passwordOverride: password)
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    public static func listDatabases(
        profile: DatabaseConnectionProfile,
        connectedProjectsByDb: [String: [String]] = [:]
    ) -> (databases: [ManagedDatabase], error: String?) {
        do {
            switch profile.engine {
            case .mysql, .mariadb:
                let sql = """
                SELECT s.schema_name,
                       COALESCE(SUM(t.data_length + t.index_length), 0) AS size_bytes,
                       COUNT(t.table_name) AS tbl_count
                FROM information_schema.schemata s
                LEFT JOIN information_schema.tables t ON t.table_schema = s.schema_name
                GROUP BY s.schema_name
                ORDER BY s.schema_name;
                """
                let rows = try runMySQLQuery(profile: profile, database: nil, sql: sql, includeHeaders: false)
                let dbs = rows.compactMap { cols -> ManagedDatabase? in
                    guard let name = cols.first, !name.isEmpty else { return nil }
                    let size = cols.count > 1 ? (Int64(cols[1]) ?? 0) : 0
                    let count = cols.count > 2 ? (Int(cols[2]) ?? 0) : 0
                    return ManagedDatabase(
                        name: name,
                        engine: profile.engine,
                        profileId: profile.id,
                        sizeBytes: size,
                        tableCount: count,
                        isConnected: true,
                        connectedProjects: connectedProjectsByDb[name.lowercased()] ?? []
                    )
                }
                return (dbs, nil)

            case .postgresql:
                let sql = """
                SELECT d.datname,
                       COALESCE(pg_database_size(d.datname), 0)
                FROM pg_database d
                WHERE NOT d.datistemplate
                ORDER BY d.datname;
                """
                let rows = try runPostgresQuery(profile: profile, database: "postgres", sql: sql, includeHeaders: false)
                var dbs: [ManagedDatabase] = []
                for cols in rows {
                    guard let name = cols.first, !name.isEmpty else { continue }
                    let size = cols.count > 1 ? (Int64(cols[1]) ?? 0) : 0
                    let tblSql = "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'public';"
                    let tblRows = (try? runPostgresQuery(profile: profile, database: name, sql: tblSql, includeHeaders: false)) ?? []
                    let tableCount = tblRows.first?.first.flatMap(Int.init) ?? 0
                    dbs.append(ManagedDatabase(
                        name: name,
                        engine: .postgresql,
                        profileId: profile.id,
                        sizeBytes: size,
                        tableCount: tableCount,
                        isConnected: true,
                        connectedProjects: connectedProjectsByDb[name.lowercased()] ?? []
                    ))
                }
                return (dbs, nil)
            }
        } catch {
            return ([], error.localizedDescription)
        }
    }

    // MARK: - Create, Rename, Delete, Export & Import

    public static func databaseExists(name: String, profile: DatabaseConnectionProfile, password: String? = nil) throws -> Bool {
        let valid = try validateIdentifier(name)
        let esc = escapeSQLLiteral(valid)
        switch profile.engine {
        case .mysql, .mariadb:
            let rows = try runMySQLQuery(
                profile: profile,
                database: nil,
                sql: "SELECT schema_name FROM information_schema.schemata WHERE schema_name = '\(esc)';",
                includeHeaders: false,
                passwordOverride: password
            )
            return !rows.isEmpty
        case .postgresql:
            let rows = try runPostgresQuery(
                profile: profile,
                database: "postgres",
                sql: "SELECT datname FROM pg_database WHERE datname = '\(esc)';",
                includeHeaders: false,
                passwordOverride: password
            )
            return !rows.isEmpty
        }
    }

    public static func createDatabase(
        name: String,
        profile: DatabaseConnectionProfile,
        overwriteIfExists: Bool = false,
        passwordOverride: String? = nil
    ) throws {
        let valid = try validateIdentifier(name)
        if isSystemDatabase(valid) {
            throw DatabaseOperationError.systemDatabaseProtected(valid)
        }
        let exists = try databaseExists(name: valid, profile: profile, password: passwordOverride)
        if exists && !overwriteIfExists {
            throw DatabaseOperationError.databaseAlreadyExists(valid)
        }

        switch profile.engine {
        case .mysql, .mariadb:
            if exists && overwriteIfExists {
                _ = try runMySQLQuery(profile: profile, database: nil, sql: "DROP DATABASE \(quoteMySQL(valid));", includeHeaders: false, passwordOverride: passwordOverride)
            }
            let sql = "CREATE DATABASE \(quoteMySQL(valid)) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
            _ = try runMySQLQuery(profile: profile, database: nil, sql: sql, includeHeaders: false, passwordOverride: passwordOverride)
        case .postgresql:
            if exists && overwriteIfExists {
                _ = try runPostgresQuery(profile: profile, database: "postgres", sql: "DROP DATABASE \(quotePG(valid));", includeHeaders: false, passwordOverride: passwordOverride)
            }
            let sql = "CREATE DATABASE \(quotePG(valid));"
            _ = try runPostgresQuery(profile: profile, database: "postgres", sql: sql, includeHeaders: false, passwordOverride: passwordOverride)
        }
    }

    public static func renameDatabase(
        oldName: String,
        newName: String,
        profile: DatabaseConnectionProfile
    ) throws {
        let oldValid = try validateIdentifier(oldName)
        let newValid = try validateIdentifier(newName)
        if isSystemDatabase(oldValid) || isSystemDatabase(newValid) {
            throw DatabaseOperationError.systemDatabaseProtected(oldValid)
        }
        guard oldValid != newValid else { return }
        if try databaseExists(name: newValid, profile: profile) {
            throw DatabaseOperationError.databaseAlreadyExists(newValid)
        }

        switch profile.engine {
        case .postgresql:
            let escOld = escapeSQLLiteral(oldValid)
            let terminateSQL = "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '\(escOld)' AND pid <> pg_backend_pid();"
            _ = try? runPostgresQuery(profile: profile, database: "postgres", sql: terminateSQL, includeHeaders: false)
            _ = try runPostgresQuery(profile: profile, database: "postgres", sql: "ALTER DATABASE \(quotePG(oldValid)) RENAME TO \(quotePG(newValid));", includeHeaders: false)

        case .mysql, .mariadb:
            // MySQL/MariaDB removed RENAME DATABASE; move tables atomically or dump/restore views
            try createDatabase(name: newValid, profile: profile)
            let escOld = escapeSQLLiteral(oldValid)
            let tablesRows = try runMySQLQuery(
                profile: profile,
                database: nil,
                sql: "SELECT table_name, table_type FROM information_schema.tables WHERE table_schema = '\(escOld)';",
                includeHeaders: false
            )
            let baseTables = tablesRows.filter { ($0.count > 1 ? $0[1] : "") == "BASE TABLE" }.compactMap(\.first)
            if !baseTables.isEmpty {
                let pairs = try baseTables.map { tbl in
                    let validTbl = try validateIdentifier(tbl)
                    return "\(quoteMySQL(oldValid)).\(quoteMySQL(validTbl)) TO \(quoteMySQL(newValid)).\(quoteMySQL(validTbl))"
                }
                _ = try runMySQLQuery(profile: profile, database: nil, sql: "RENAME TABLE \(pairs.joined(separator: ", "));", includeHeaders: false)
            }
            _ = try runMySQLQuery(profile: profile, database: nil, sql: "DROP DATABASE \(quoteMySQL(oldValid));", includeHeaders: false)
        }
    }

    public static func deleteDatabase(
        _ db: ManagedDatabase,
        profile: DatabaseConnectionProfile,
        allowIfUsedByProjects: Bool = false
    ) throws {
        let valid = try validateIdentifier(db.name)
        if isSystemDatabase(valid) {
            throw DatabaseOperationError.systemDatabaseProtected(valid)
        }
        if !allowIfUsedByProjects && !db.connectedProjects.isEmpty {
            throw DatabaseOperationError.databaseInUseByProjects(name: valid, projects: db.connectedProjects)
        }

        switch profile.engine {
        case .mysql, .mariadb:
            _ = try runMySQLQuery(profile: profile, database: nil, sql: "DROP DATABASE \(quoteMySQL(valid));", includeHeaders: false)
        case .postgresql:
            let esc = escapeSQLLiteral(valid)
            let terminateSQL = "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '\(esc)' AND pid <> pg_backend_pid();"
            _ = try? runPostgresQuery(profile: profile, database: "postgres", sql: terminateSQL, includeHeaders: false)
            _ = try runPostgresQuery(profile: profile, database: "postgres", sql: "DROP DATABASE \(quotePG(valid));", includeHeaders: false)
        }
    }

    public static func exportSQL(
        databaseName: String,
        profile: DatabaseConnectionProfile,
        destinationURL: URL
    ) throws {
        let valid = try validateIdentifier(databaseName)
        let password = DatabaseKeychainStore.loadPassword(forProfileId: profile.id) ?? ""

        switch profile.engine {
        case .mysql, .mariadb:
            guard let dumpBin = RuntimeEnvironmentService.resolveExecutable("mysqldump")
                ?? RuntimeEnvironmentService.resolveExecutable("mariadb-dump") else {
                throw DatabaseOperationError.cliNotInstalled("mysqldump")
            }
            let env = password.isEmpty ? [:] : ["MYSQL_PWD": password]
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: dumpBin,
                arguments: ["--single-transaction", "--routines", "--triggers", "-h", profile.host, "-P", "\(profile.port)", "-u", profile.username, valid],
                extraEnvironment: env,
                timeoutSeconds: 180
            )
            if res.exitCode != 0 {
                throw DatabaseOperationError.commandFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            try res.stdout.write(to: destinationURL, atomically: true, encoding: .utf8)

        case .postgresql:
            guard let dumpBin = RuntimeEnvironmentService.resolveExecutable("pg_dump") else {
                throw DatabaseOperationError.cliNotInstalled("pg_dump")
            }
            let env = password.isEmpty ? [:] : ["PGPASSWORD": password]
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: dumpBin,
                arguments: ["--no-owner", "--no-acl", "-h", profile.host, "-p", "\(profile.port)", "-U", profile.username, "-f", destinationURL.path, valid],
                extraEnvironment: env,
                timeoutSeconds: 180
            )
            if res.exitCode != 0 {
                throw DatabaseOperationError.commandFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    public static func importSQL(
        databaseName: String,
        profile: DatabaseConnectionProfile,
        sqlFileURL: URL
    ) throws {
        let valid = try validateIdentifier(databaseName)
        guard FileManager.default.isReadableFile(atPath: sqlFileURL.path) else {
            throw DatabaseOperationError.commandFailed("SQL file not found or unreadable: \(sqlFileURL.path)")
        }
        let password = DatabaseKeychainStore.loadPassword(forProfileId: profile.id) ?? ""

        switch profile.engine {
        case .mysql, .mariadb:
            let bin = try resolveMySQLCLI(engine: profile.engine)
            let env = password.isEmpty ? [:] : ["MYSQL_PWD": password]
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["--protocol=TCP", "-h", profile.host, "-P", "\(profile.port)", "-u", profile.username, valid]
            proc.environment = RuntimeEnvironmentService.enrichedEnvironment(extra: env)
            let fileHandle = try FileHandle(forReadingFrom: sqlFileURL)
            defer { try? fileHandle.close() }
            let errPipe = Pipe()
            proc.standardInput = fileHandle
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            try proc.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if proc.terminationStatus != 0 {
                let msg = String(data: errData, encoding: .utf8) ?? "MySQL import failed"
                throw DatabaseOperationError.commandFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
            }

        case .postgresql:
            guard let psqlBin = RuntimeEnvironmentService.resolveExecutable("psql") else {
                throw DatabaseOperationError.cliNotInstalled("psql")
            }
            let env = password.isEmpty ? [:] : ["PGPASSWORD": password]
            let res = RuntimeEnvironmentService.runCommand(
                executablePath: psqlBin,
                arguments: ["-h", profile.host, "-p", "\(profile.port)", "-U", profile.username, "-d", valid, "-v", "ON_ERROR_STOP=1", "-f", sqlFileURL.path],
                extraEnvironment: env,
                timeoutSeconds: 300
            )
            if res.exitCode != 0 {
                let msg = res.stderr.isEmpty ? res.stdout : res.stderr
                throw DatabaseOperationError.commandFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    // MARK: - Schema & Record Browsing (Used by both UI and Local Browser DB Server)

    public static func fetchSchemaDetails(
        for db: ManagedDatabase,
        profile: DatabaseConnectionProfile,
        selectedTable: String? = nil,
        searchQuery: String = "",
        page: Int = 0,
        pageSize: Int = 50
    ) throws -> DatabaseSchemaDetails {
        let validDb = try validateIdentifier(db.name)
        let tables = try listTables(database: validDb, profile: profile)
        let chosenTable: String? = {
            if let requested = selectedTable, tables.contains(where: { $0.name == requested }) {
                return requested
            }
            return tables.first?.name
        }()

        guard let table = chosenTable else {
            return DatabaseSchemaDetails(
                database: db,
                tables: tables,
                selectedTable: nil,
                columns: [],
                indexes: [],
                foreignKeys: [],
                recordsPage: DatabaseTableRecordsPage(columns: [], rows: [], totalRows: 0, page: 0, pageSize: pageSize)
            )
        }

        let validTable = try validateIdentifier(table)
        let columns = try listColumns(database: validDb, table: validTable, profile: profile)
        let indexes = try listIndexes(database: validDb, table: validTable, profile: profile)
        let fks = try listForeignKeys(database: validDb, table: validTable, profile: profile)
        let records = try fetchTableRecords(
            database: validDb,
            table: validTable,
            columnNames: columns.map(\.name),
            profile: profile,
            searchQuery: searchQuery,
            page: page,
            pageSize: pageSize
        )

        return DatabaseSchemaDetails(
            database: db,
            tables: tables,
            selectedTable: validTable,
            columns: columns,
            indexes: indexes,
            foreignKeys: fks,
            recordsPage: records
        )
    }

    public static func listTables(database: String, profile: DatabaseConnectionProfile) throws -> [DatabaseTableSummary] {
        let escDb = escapeSQLLiteral(database)
        switch profile.engine {
        case .mysql, .mariadb:
            let sql = """
            SELECT table_name, COALESCE(table_rows, 0), COALESCE(data_length + index_length, 0), COALESCE(engine, table_type)
            FROM information_schema.tables
            WHERE table_schema = '\(escDb)'
            ORDER BY table_name;
            """
            let rows = try runMySQLQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard let name = cols.first, !name.isEmpty else { return nil }
                return DatabaseTableSummary(
                    name: name,
                    rowCount: cols.count > 1 ? (Int(cols[1]) ?? 0) : 0,
                    sizeBytes: cols.count > 2 ? (Int64(cols[2]) ?? 0) : 0,
                    engineOrType: cols.count > 3 ? cols[3] : "TABLE"
                )
            }
        case .postgresql:
            let sql = """
            SELECT c.relname,
                   GREATEST(0, COALESCE(s.n_live_tup, c.reltuples::bigint, 0)),
                   COALESCE(pg_total_relation_size(c.oid), 0),
                   CASE c.relkind WHEN 'v' THEN 'VIEW' ELSE 'TABLE' END
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            LEFT JOIN pg_stat_user_tables s ON s.relid = c.oid
            WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v')
            ORDER BY c.relname;
            """
            let rows = try runPostgresQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard let name = cols.first, !name.isEmpty else { return nil }
                return DatabaseTableSummary(
                    name: name,
                    rowCount: cols.count > 1 ? (Int(cols[1]) ?? 0) : 0,
                    sizeBytes: cols.count > 2 ? (Int64(cols[2]) ?? 0) : 0,
                    engineOrType: cols.count > 3 ? cols[3] : "TABLE"
                )
            }
        }
    }

    public static func listColumns(database: String, table: String, profile: DatabaseConnectionProfile) throws -> [DatabaseColumnInfo] {
        let escDb = escapeSQLLiteral(database)
        let escTbl = escapeSQLLiteral(table)
        switch profile.engine {
        case .mysql, .mariadb:
            let sql = """
            SELECT column_name, column_type, is_nullable, column_key, COALESCE(column_default, ''), COALESCE(extra, '')
            FROM information_schema.columns
            WHERE table_schema = '\(escDb)' AND table_name = '\(escTbl)'
            ORDER BY ordinal_position;
            """
            let rows = try runMySQLQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard cols.count >= 6 else { return nil }
                return DatabaseColumnInfo(
                    name: cols[0],
                    dataType: cols[1],
                    isNullable: cols[2].uppercased() == "YES",
                    isPrimaryKey: cols[3].uppercased() == "PRI",
                    defaultValue: cols[4].isEmpty ? nil : cols[4],
                    extra: cols[5]
                )
            }
        case .postgresql:
            let sql = """
            SELECT a.attname,
                   pg_catalog.format_type(a.atttypid, a.atttypmod),
                   CASE WHEN a.attnotnull THEN 'NO' ELSE 'YES' END,
                   CASE WHEN EXISTS(SELECT 1 FROM pg_index i WHERE i.indrelid = c.oid AND i.indisprimary AND a.attnum = ANY(i.indkey)) THEN 'PRI' ELSE '' END,
                   COALESCE(pg_get_expr(ad.adbin, ad.adrelid), ''),
                   ''
            FROM pg_attribute a
            JOIN pg_class c ON c.oid = a.attrelid
            JOIN pg_namespace n ON n.oid = c.relnamespace
            LEFT JOIN pg_attrdef ad ON ad.adrelid = a.attrelid AND ad.adnum = a.attnum
            WHERE n.nspname = 'public' AND c.relname = '\(escTbl)' AND a.attnum > 0 AND NOT a.attisdropped
            ORDER BY a.attnum;
            """
            let rows = try runPostgresQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard cols.count >= 5 else { return nil }
                return DatabaseColumnInfo(
                    name: cols[0],
                    dataType: cols[1],
                    isNullable: cols[2] == "YES",
                    isPrimaryKey: cols[3] == "PRI",
                    defaultValue: cols[4].isEmpty ? nil : cols[4],
                    extra: ""
                )
            }
        }
    }

    public static func listIndexes(database: String, table: String, profile: DatabaseConnectionProfile) throws -> [DatabaseIndexInfo] {
        let escDb = escapeSQLLiteral(database)
        let escTbl = escapeSQLLiteral(table)
        switch profile.engine {
        case .mysql, .mariadb:
            let sql = """
            SELECT index_name, GROUP_CONCAT(column_name ORDER BY seq_in_index SEPARATOR ','), MIN(non_unique), MIN(index_type)
            FROM information_schema.statistics
            WHERE table_schema = '\(escDb)' AND table_name = '\(escTbl)'
            GROUP BY index_name;
            """
            let rows = try runMySQLQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard cols.count >= 4 else { return nil }
                return DatabaseIndexInfo(
                    name: cols[0],
                    columns: cols[1].split(separator: ",").map(String.init),
                    isUnique: cols[2] == "0",
                    isPrimary: cols[0].uppercased() == "PRIMARY",
                    indexType: cols[3]
                )
            }
        case .postgresql:
            let sql = """
            SELECT i.relname,
                   COALESCE(array_to_string(ARRAY(
                       SELECT a.attname
                       FROM unnest(ix.indkey) WITH ORDINALITY AS k(attnum, ord)
                       JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = k.attnum
                       ORDER BY k.ord
                   ), ','), ''),
                   ix.indisunique,
                   ix.indisprimary,
                   am.amname
            FROM pg_class t
            JOIN pg_namespace n ON n.oid = t.relnamespace
            JOIN pg_index ix ON ix.indrelid = t.oid
            JOIN pg_class i ON i.oid = ix.indexrelid
            JOIN pg_am am ON am.oid = i.relam
            WHERE n.nspname = 'public' AND t.relname = '\(escTbl)';
            """
            let rows = try runPostgresQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard cols.count >= 5 else { return nil }
                return DatabaseIndexInfo(
                    name: cols[0],
                    columns: cols[1].split(separator: ",").map(String.init),
                    isUnique: cols[2] == "t" || cols[2] == "true",
                    isPrimary: cols[3] == "t" || cols[3] == "true",
                    indexType: cols[4]
                )
            }
        }
    }

    public static func listForeignKeys(database: String, table: String, profile: DatabaseConnectionProfile) throws -> [DatabaseForeignKeyInfo] {
        let escDb = escapeSQLLiteral(database)
        let escTbl = escapeSQLLiteral(table)
        switch profile.engine {
        case .mysql, .mariadb:
            let sql = """
            SELECT constraint_name, column_name, referenced_table_name, referenced_column_name
            FROM information_schema.key_column_usage
            WHERE table_schema = '\(escDb)' AND table_name = '\(escTbl)' AND referenced_table_name IS NOT NULL;
            """
            let rows = try runMySQLQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard cols.count >= 4 else { return nil }
                return DatabaseForeignKeyInfo(
                    constraintName: cols[0],
                    columnName: cols[1],
                    referencedTable: cols[2],
                    referencedColumn: cols[3]
                )
            }
        case .postgresql:
            let sql = """
            SELECT tc.constraint_name, kcu.column_name, ccu.table_name, ccu.column_name
            FROM information_schema.table_constraints tc
            JOIN information_schema.key_column_usage kcu
              ON tc.constraint_name = kcu.constraint_name AND tc.table_schema = kcu.table_schema
            JOIN information_schema.constraint_column_usage ccu
              ON ccu.constraint_name = tc.constraint_name AND ccu.table_schema = tc.table_schema
            WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = 'public' AND tc.table_name = '\(escTbl)';
            """
            let rows = try runPostgresQuery(profile: profile, database: database, sql: sql, includeHeaders: false)
            return rows.compactMap { cols in
                guard cols.count >= 4 else { return nil }
                return DatabaseForeignKeyInfo(
                    constraintName: cols[0],
                    columnName: cols[1],
                    referencedTable: cols[2],
                    referencedColumn: cols[3]
                )
            }
        }
    }

    public static func fetchTableRecords(
        database: String,
        table: String,
        columnNames: [String],
        profile: DatabaseConnectionProfile,
        searchQuery: String = "",
        page: Int = 0,
        pageSize: Int = 50
    ) throws -> DatabaseTableRecordsPage {
        let validTable = try validateIdentifier(table)
        let safePage = max(0, page)
        let safeLimit = min(200, max(1, pageSize))
        let offset = safePage * safeLimit
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        let quotedTable = (profile.engine == .postgresql) ? quotePG(validTable) : quoteMySQL(validTable)
        var whereClause = ""
        if !trimmedQuery.isEmpty && !columnNames.isEmpty {
            let escSearch = escapeSQLLiteral(trimmedQuery)
            let preds: [String] = columnNames.compactMap { rawCol in
                guard let col = try? validateIdentifier(rawCol) else { return nil }
                if profile.engine == .postgresql {
                    return "CAST(\(quotePG(col)) AS TEXT) ILIKE '%\(escSearch)%'"
                } else {
                    return "CAST(\(quoteMySQL(col)) AS CHAR) LIKE '%\(escSearch)%'"
                }
            }
            if !preds.isEmpty {
                whereClause = " WHERE " + preds.joined(separator: " OR ")
            }
        }

        let countSql = "SELECT COUNT(*) FROM \(quotedTable)\(whereClause);"
        let dataSql = "SELECT * FROM \(quotedTable)\(whereClause) LIMIT \(safeLimit) OFFSET \(offset);"

        switch profile.engine {
        case .mysql, .mariadb:
            let countRows = try runMySQLQuery(profile: profile, database: database, sql: countSql, includeHeaders: false)
            let total = countRows.first?.first.flatMap(Int.init) ?? 0
            let allRows = try runMySQLQuery(profile: profile, database: database, sql: dataSql, includeHeaders: true)
            let headers = allRows.first ?? columnNames
            let dataRows = allRows.dropFirst().map { row in
                row.map { $0 == "NULL" ? nil : $0 }
            }
            return DatabaseTableRecordsPage(columns: headers, rows: Array(dataRows), totalRows: total, page: safePage, pageSize: safeLimit)

        case .postgresql:
            let countRows = try runPostgresQuery(profile: profile, database: database, sql: countSql, includeHeaders: false)
            let total = countRows.first?.first.flatMap(Int.init) ?? 0
            let allRows = try runPostgresQuery(profile: profile, database: database, sql: dataSql, includeHeaders: true)
            let headers = allRows.first ?? columnNames
            let dataRows = allRows.dropFirst().map { row in
                row.map { $0 == "\\N" ? nil : $0 }
            }
            return DatabaseTableRecordsPage(columns: headers, rows: Array(dataRows), totalRows: total, page: safePage, pageSize: safeLimit)
        }
    }

    // MARK: - Low-Level CLI Query Runners (Passwords in Env ONLY)

    private static func resolveMySQLCLI(engine: DatabaseEngineType) throws -> String {
        let primary = engine == .mariadb ? "mariadb" : "mysql"
        let secondary = engine == .mariadb ? "mysql" : "mariadb"
        guard let bin = RuntimeEnvironmentService.resolveExecutable(primary)
            ?? RuntimeEnvironmentService.resolveExecutable(secondary) else {
            throw DatabaseOperationError.cliNotInstalled(engine.displayName)
        }
        return bin
    }

    @discardableResult
    private static func runMySQLQuery(
        profile: DatabaseConnectionProfile,
        database: String?,
        sql: String,
        includeHeaders: Bool,
        passwordOverride: String? = nil
    ) throws -> [[String]] {
        let bin = try resolveMySQLCLI(engine: profile.engine)
        let password = passwordOverride ?? DatabaseKeychainStore.loadPassword(forProfileId: profile.id) ?? ""
        let env = password.isEmpty ? [:] : ["MYSQL_PWD": password]

        var args = [
            "--protocol=TCP",
            "-h", profile.host,
            "-P", "\(profile.port)",
            "-u", profile.username,
            "--default-character-set=utf8mb4",
            "-B",
            "--raw"
        ]
        if !includeHeaders {
            args.append("-N")
        }
        args.append(contentsOf: ["-e", sql])
        if let database, !database.isEmpty {
            args.append(database)
        }

        let res = RuntimeEnvironmentService.runCommand(
            executablePath: bin,
            arguments: args,
            extraEnvironment: env,
            timeoutSeconds: 20
        )
        if res.exitCode != 0 {
            let msg = res.stderr.isEmpty ? res.stdout : res.stderr
            throw DatabaseOperationError.connectionFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parseDelimitedLines(res.stdout, separator: "\t")
    }

    @discardableResult
    private static func runPostgresQuery(
        profile: DatabaseConnectionProfile,
        database: String?,
        sql: String,
        includeHeaders: Bool,
        passwordOverride: String? = nil
    ) throws -> [[String]] {
        guard let psqlBin = RuntimeEnvironmentService.resolveExecutable("psql") else {
            throw DatabaseOperationError.cliNotInstalled("PostgreSQL (psql)")
        }
        let password = passwordOverride ?? DatabaseKeychainStore.loadPassword(forProfileId: profile.id) ?? ""
        let env = password.isEmpty ? [:] : ["PGPASSWORD": password]

        var args = [
            "-h", profile.host,
            "-p", "\(profile.port)",
            "-U", profile.username,
            "-d", database ?? "postgres",
            "-v", "ON_ERROR_STOP=1",
            "-A",
            "-F", fieldSeparator,
            "-P", "footer=off",
            "-P", "null=\\N"
        ]
        if !includeHeaders {
            args.append("-t")
        }
        args.append(contentsOf: ["-c", sql])

        let res = RuntimeEnvironmentService.runCommand(
            executablePath: psqlBin,
            arguments: args,
            extraEnvironment: env,
            timeoutSeconds: 20
        )
        if res.exitCode != 0 {
            let msg = res.stderr.isEmpty ? res.stdout : res.stderr
            throw DatabaseOperationError.connectionFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parseDelimitedLines(res.stdout, separator: fieldSeparator)
    }

    private static func parseDelimitedLines(_ output: String, separator: String) -> [[String]] {
        output
            .split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            .map { line in
                line.components(separatedBy: separator)
            }
    }
}
