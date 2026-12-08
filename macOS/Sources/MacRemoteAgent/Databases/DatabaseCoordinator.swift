import Foundation
import SwiftUI
import AppKit

@MainActor
public final class DatabaseCoordinator: ObservableObject {
    @Published public var services: [DatabaseServiceStatus] = []
    @Published public var profiles: [DatabaseConnectionProfile] = []
    @Published public var selectedProfileId: String = ""
    @Published public var databases: [ManagedDatabase] = []
    @Published public var selectedDatabase: ManagedDatabase? = nil
    @Published public var schemaDetails: DatabaseSchemaDetails? = nil
    @Published public var selectedTable: String? = nil
    @Published public var recordSearchQuery = ""
    @Published public var recordPage = 0
    @Published public var inspectorTab = 0 // 0=Records, 1=Columns, 2=Indexes, 3=Relationships
    @Published public var workspaceViewMode = 0 // 0=Database Map, 1=Data Studio
    @Published public var showDatabaseListPane = true
    @Published public var showDatabaseTablesPane = true
    @Published public var databaseListWidth: CGFloat = 245
    @Published public var databaseTablesWidth: CGFloat = 195
    @Published public var searchDatabaseQuery = ""
    @Published public var engineFilter: DatabaseEngineType? = nil

    @Published public var isLoading = false
    @Published public var statusMessage: String? = nil
    @Published public var errorMessage: String? = nil

    // Sheets & Confirmations
    @Published public var showCreateDbSheet = false
    @Published public var newDbName = ""
    @Published public var newDbProfileId = ""

    @Published public var renameTargetDb: ManagedDatabase? = nil
    @Published public var renameNewName = ""

    @Published public var pendingDeleteDb: ManagedDatabase? = nil
    @Published public var pendingStopService: DatabaseServiceStatus? = nil

    @Published public var editingProfile: DatabaseConnectionProfile? = nil
    @Published public var editProfileHost = "127.0.0.1"
    @Published public var editProfilePort = "3306"
    @Published public var editProfileUsername = "root"
    @Published public var editProfilePassword = ""
    @Published public var editProfileName = ""

    private let webServer = LocalDatabaseWebServer()
    private var startedFormulasByOneMac = Set<String>()
    private var connectedProjectsProvider: (@MainActor () -> [String: [String]])?

    public init() {
        profiles = DatabaseKeychainStore.loadProfiles()
        selectedProfileId = profiles.first?.id ?? ""
        newDbProfileId = selectedProfileId
    }

    public func setConnectedProjectsProvider(_ provider: @escaping @MainActor () -> [String: [String]]) {
        self.connectedProjectsProvider = provider
    }

    public var filteredDatabases: [ManagedDatabase] {
        let q = searchDatabaseQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return databases.filter { db in
            if let filter = engineFilter, db.engine != filter { return false }
            if !q.isEmpty && !db.name.lowercased().contains(q) && !db.engine.displayName.lowercased().contains(q) {
                return false
            }
            return true
        }
    }

    public func profile(for profileId: String) -> DatabaseConnectionProfile? {
        profiles.first(where: { $0.id == profileId })
    }

    public func activeConnectedProjectsMap() -> [String: [String]] {
        connectedProjectsProvider?() ?? [:]
    }

    // MARK: - Refresh Services & Databases

    public func refreshAll() {
        isLoading = true
        errorMessage = nil
        let currentProfiles = profiles
        let startedSet = startedFormulasByOneMac
        let projectLinks = activeConnectedProjectsMap()

        Task.detached(priority: .utility) {
            let detectedServices = DatabaseServiceManager.detectDatabaseServices(startedByOneMac: startedSet)
            var allDbs: [ManagedDatabase] = []
            var profileErrors: [String] = []

            for profile in currentProfiles {
                let svcRunning = detectedServices.first(where: { $0.engine == profile.engine && $0.port == profile.port })?.isRunning
                    ?? detectedServices.first(where: { $0.engine == profile.engine })?.isRunning
                    ?? false
                guard svcRunning else { continue }

                let res = DatabaseServiceManager.listDatabases(profile: profile, connectedProjectsByDb: projectLinks)
                allDbs.append(contentsOf: res.databases)
                if let err = res.error {
                    profileErrors.append("\(profile.name): \(err)")
                }
            }

            await MainActor.run {
                self.services = detectedServices
                self.databases = allDbs
                if let selected = self.selectedDatabase,
                   let updated = allDbs.first(where: { $0.id == selected.id }) {
                    self.selectedDatabase = updated
                } else if self.selectedDatabase == nil {
                    self.selectedDatabase = allDbs.first(where: { !DatabaseServiceManager.isSystemDatabase($0.name) }) ?? allDbs.first
                }
                if !profileErrors.isEmpty && allDbs.isEmpty {
                    self.errorMessage = profileErrors.joined(separator: "\n")
                }
                self.isLoading = false
                if let sel = self.selectedDatabase {
                    self.loadSchemaDetails(for: sel)
                }
            }
        }
    }

    public func selectDatabase(_ db: ManagedDatabase) {
        selectedDatabase = db
        selectedTable = nil
        recordPage = 0
        recordSearchQuery = ""
        loadSchemaDetails(for: db)
    }

    public func loadSchemaDetails(for db: ManagedDatabase? = nil) {
        guard let target = db ?? selectedDatabase,
              let prof = profile(for: target.profileId) else { return }
        let table = selectedTable
        let query = recordSearchQuery
        let page = recordPage

        Task.detached(priority: .utility) {
            do {
                let details = try DatabaseServiceManager.fetchSchemaDetails(
                    for: target,
                    profile: prof,
                    selectedTable: table,
                    searchQuery: query,
                    page: page,
                    pageSize: 50
                )
                await MainActor.run {
                    self.schemaDetails = details
                    self.selectedTable = details.selectedTable
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Live Database (Browser)

    public func openLiveDatabase(_ db: ManagedDatabase) {
        errorMessage = nil
        let snapshotDatabases = databases
        let snapshotProfiles = profiles

        Task {
            do {
                _ = try await webServer.ensureStarted(
                    allDatabasesProvider: { snapshotDatabases },
                    resolver: { dbId, table, search, page, pageSize in
                        guard let matchedDb = snapshotDatabases.first(where: { $0.id == dbId }),
                              let matchedProfile = snapshotProfiles.first(where: { $0.id == matchedDb.profileId }) else {
                            throw DatabaseOperationError.connectionFailed("Database not found.")
                        }
                        return try DatabaseServiceManager.fetchSchemaDetails(
                            for: matchedDb,
                            profile: matchedProfile,
                            selectedTable: table,
                            searchQuery: search,
                            page: page,
                            pageSize: pageSize
                        )
                    }
                )
                guard let url = await webServer.liveURL(for: db.id) else {
                    errorMessage = "Could not build local browser URL."
                    return
                }
                NSWorkspace.shared.open(url)
                statusMessage = "Opened \(db.name) in local Database Studio (\(url.host ?? "127.0.0.1"):\(url.port ?? 0))."
            } catch {
                errorMessage = "Failed to start local database browser server: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Service Lifecycle

    public func requestServiceAction(_ service: DatabaseServiceStatus, action: String) {
        if action == "stop" {
            let activeProjects = databases
                .filter { $0.engine == service.engine && !$0.connectedProjects.isEmpty }
                .flatMap(\.connectedProjects)
            if !activeProjects.isEmpty {
                pendingStopService = service
                return
            }
        }
        performServiceAction(service, action: action)
    }

    public func performServiceAction(_ service: DatabaseServiceStatus, action: String) {
        pendingStopService = nil
        isLoading = true
        errorMessage = nil
        Task.detached(priority: .utility) {
            do {
                try DatabaseServiceManager.controlService(service, action: action)
                await MainActor.run {
                    if action == "start" || action == "restart" {
                        self.startedFormulasByOneMac.insert(service.formulaName)
                    } else if action == "stop" {
                        self.startedFormulasByOneMac.remove(service.formulaName)
                    }
                    self.statusMessage = "\(service.displayName): \(action) completed."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Create / Rename / Delete / Import / Export

    public func createNewDatabase() {
        let name = newDbName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prof = profile(for: newDbProfileId) ?? profiles.first else {
            errorMessage = "Select a database connection profile first."
            return
        }
        isLoading = true
        errorMessage = nil
        Task.detached(priority: .utility) {
            do {
                try DatabaseServiceManager.createDatabase(name: name, profile: prof)
                await MainActor.run {
                    self.showCreateDbSheet = false
                    self.newDbName = ""
                    self.statusMessage = "Created database '\(name)' on \(prof.name)."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func performRenameDatabase() {
        guard let target = renameTargetDb,
              let prof = profile(for: target.profileId) else { return }
        let newName = renameNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        isLoading = true
        errorMessage = nil
        Task.detached(priority: .utility) {
            do {
                try DatabaseServiceManager.renameDatabase(oldName: target.name, newName: newName, profile: prof)
                await MainActor.run {
                    self.renameTargetDb = nil
                    self.renameNewName = ""
                    self.selectedDatabase = nil
                    self.statusMessage = "Renamed '\(target.name)' to '\(newName)'."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func confirmDeleteDatabase(_ db: ManagedDatabase, forceIfConnected: Bool = false) {
        pendingDeleteDb = nil
        guard let prof = profile(for: db.profileId) else { return }
        isLoading = true
        errorMessage = nil
        Task.detached(priority: .utility) {
            do {
                try DatabaseServiceManager.deleteDatabase(db, profile: prof, allowIfUsedByProjects: forceIfConnected)
                await MainActor.run {
                    if self.selectedDatabase?.id == db.id {
                        self.selectedDatabase = nil
                        self.schemaDetails = nil
                    }
                    self.statusMessage = "Deleted database '\(db.name)'."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func exportDatabaseWithPanel(_ db: ManagedDatabase) {
        guard let prof = profile(for: db.profileId) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(db.name)-\(Int(Date().timeIntervalSince1970)).sql"
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                self.isLoading = true
                Task.detached(priority: .utility) {
                    do {
                        try DatabaseServiceManager.exportSQL(databaseName: db.name, profile: prof, destinationURL: url)
                        await MainActor.run {
                            self.isLoading = false
                            self.statusMessage = "Exported '\(db.name)' to \(url.lastPathComponent)."
                        }
                    } catch {
                        await MainActor.run {
                            self.isLoading = false
                            self.errorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    public func importSQLWithPanel(_ db: ManagedDatabase) {
        guard let prof = profile(for: db.profileId) else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                self.isLoading = true
                Task.detached(priority: .utility) {
                    do {
                        try DatabaseServiceManager.importSQL(databaseName: db.name, profile: prof, sqlFileURL: url)
                        await MainActor.run {
                            self.statusMessage = "Imported \(url.lastPathComponent) into '\(db.name)'."
                            self.refreshAll()
                        }
                    } catch {
                        await MainActor.run {
                            self.isLoading = false
                            self.errorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    // MARK: - Profile & Keychain Credential Editing

    public func beginEditProfile(_ profile: DatabaseConnectionProfile) {
        editingProfile = profile
        editProfileName = profile.name
        editProfileHost = profile.host
        editProfilePort = "\(profile.port)"
        editProfileUsername = profile.username
        editProfilePassword = DatabaseKeychainStore.loadPassword(forProfileId: profile.id) ?? ""
    }

    public func saveEditedProfile() {
        guard var current = editingProfile else { return }
        current.name = editProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? current.name : editProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        current.host = editProfileHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "127.0.0.1" : editProfileHost.trimmingCharacters(in: .whitespacesAndNewlines)
        current.port = Int(editProfilePort) ?? current.engine.defaultPort
        current.username = editProfileUsername.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try DatabaseKeychainStore.savePassword(editProfilePassword, forProfileId: current.id)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        if let idx = profiles.firstIndex(where: { $0.id == current.id }) {
            profiles[idx] = current
        } else {
            profiles.append(current)
        }
        DatabaseKeychainStore.saveProfiles(profiles)
        editingProfile = nil
        editProfilePassword = ""

        let res = DatabaseServiceManager.testConnection(profile: current, password: DatabaseKeychainStore.loadPassword(forProfileId: current.id))
        switch res {
        case .success:
            statusMessage = "Saved connection '\(current.name)' in macOS Keychain & verified connection."
        case .failure(let err):
            errorMessage = "Saved connection in Keychain, but test failed: \(err.localizedDescription)"
        }
        refreshAll()
    }

    public func stopWebServer() {
        Task {
            await webServer.stop()
        }
    }
}
