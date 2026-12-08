import Foundation

public enum DatabaseKeychainStore {
    private static let service = "com.onemac.databases"
    public static let profilesKey = "OneMac.DatabaseConnectionProfiles"

    public static func savePassword(_ password: String, forProfileId profileId: String) throws {
        if password.isEmpty {
            deletePassword(forProfileId: profileId)
            return
        }
        try OneMacKeychain.saveSecret(password, service: service, account: "db-password.\(profileId)")
    }

    public static func loadPassword(forProfileId profileId: String) -> String? {
        OneMacKeychain.loadSecret(service: service, account: "db-password.\(profileId)")
    }

    public static func deletePassword(forProfileId profileId: String) {
        OneMacKeychain.deleteSecret(service: service, account: "db-password.\(profileId)")
    }

    public static func loadProfiles(defaults: UserDefaults = .standard, key: String = profilesKey) -> [DatabaseConnectionProfile] {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([DatabaseConnectionProfile].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        return defaultDiscoveredProfiles()
    }

    public static func saveProfiles(_ profiles: [DatabaseConnectionProfile], defaults: UserDefaults = .standard, key: String = profilesKey) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: key)
    }

    public static func defaultDiscoveredProfiles() -> [DatabaseConnectionProfile] {
        var result: [DatabaseConnectionProfile] = []
        let user = NSUserName()
        result.append(DatabaseConnectionProfile(
            id: "postgresql-5432",
            name: "Local PostgreSQL (5432)",
            engine: .postgresql,
            host: "127.0.0.1",
            port: 5432,
            username: user
        ))

        let listeningPorts = PortManagerService.listPorts(includeAllStates: false)
        if listeningPorts.contains(where: { $0.port == 5433 && $0.processName.lowercased().contains("postgres") })
            || FileManager.default.fileExists(atPath: "/opt/homebrew/opt/postgresql@18")
            || FileManager.default.fileExists(atPath: "/opt/homebrew/opt/postgresql@15") {
            result.append(DatabaseConnectionProfile(
                id: "postgresql-5433",
                name: "Local PostgreSQL (5433)",
                engine: .postgresql,
                host: "127.0.0.1",
                port: 5433,
                username: user
            ))
        }

        result.append(DatabaseConnectionProfile(
            id: "mysql-3306",
            name: "Local MySQL (3306)",
            engine: .mysql,
            host: "127.0.0.1",
            port: 3306,
            username: "root"
        ))

        if RuntimeEnvironmentService.resolveExecutable("mariadb") != nil
            || FileManager.default.fileExists(atPath: "/opt/homebrew/opt/mariadb") {
            result.append(DatabaseConnectionProfile(
                id: "mariadb-3306",
                name: "Local MariaDB (3306)",
                engine: .mariadb,
                host: "127.0.0.1",
                port: 3306,
                username: "root"
            ))
        }
        return result
    }
}
