import Foundation
import SwiftUI
import AppKit

@MainActor
public final class CleanerCoordinator: ObservableObject {
    @Published public var selectedTab: CleanerTab = .storage

    // Storage
    @Published public var storageOverview: StorageOverview?
    @Published public var isAnalyzingStorage = false

    // Junk Scanner
    @Published public var junkItems: [JunkItem] = []
    @Published public var isScanningJunk = false
    @Published public var junkScanStatus = ""
    @Published public var selectedJunkCategory: JunkCategory? = nil
    @Published public var showCleanJunkConfirmation = false

    // Large File Finder
    @Published public var largeFiles: [LargeFileItem] = []
    @Published public var isScanningLargeFiles = false
    @Published public var largeFilesScanStatus = ""
    @Published public var largeFileThreshold: LargeFileThreshold = .mb100
    @Published public var largeFileSortOrder: LargeFileSortOrder = .sizeDesc
    @Published public var largeFileSearchQuery = ""
    @Published public var showTrashLargeFilesConfirmation = false
    @Published public var previewLargeFile: LargeFileItem? = nil

    // Installed Applications
    @Published public var installedApps: [InstalledAppItem] = []
    @Published public var isScanningApps = false
    @Published public var appsScanStatus = ""
    @Published public var appSearchQuery = ""
    @Published public var appSortOrder: AppSortOrder = .sizeDesc
    @Published public var appToRename: InstalledAppItem? = nil
    @Published public var renameDraft = ""
    @Published public var appToUninstall: InstalledAppItem? = nil
    @Published public var includeSupportFilesOnUninstall = true

    // Feedback Banner
    @Published public var statusMessage: String? = nil
    @Published public var errorMessage: String? = nil

    private var storageTask: Task<Void, Never>?
    private var junkTask: Task<Void, Never>?
    private var largeFileTask: Task<Void, Never>?
    private var appsTask: Task<Void, Never>?

    public init() {}

    // MARK: - Computed Properties

    public var totalRecoverableBytes: Int64 {
        junkItems.reduce(0) { $0 + $1.size }
    }

    public var selectedJunkBytes: Int64 {
        junkItems.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    public var selectedJunkItems: [JunkItem] {
        junkItems.filter(\.isSelected)
    }

    public var filteredJunkItems: [JunkItem] {
        guard let cat = selectedJunkCategory else { return junkItems }
        return junkItems.filter { $0.category == cat }
    }

    public var filteredLargeFiles: [LargeFileItem] {
        let query = largeFileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = largeFiles.filter { item in
            guard item.size >= largeFileThreshold.rawValue else { return false }
            if query.isEmpty { return true }
            return item.name.lowercased().contains(query)
                || item.url.path.lowercased().contains(query)
                || item.fileType.lowercased().contains(query)
        }
        switch largeFileSortOrder {
        case .sizeDesc: return filtered.sorted { $0.size > $1.size }
        case .sizeAsc: return filtered.sorted { $0.size < $1.size }
        case .dateDesc: return filtered.sorted { $0.modifiedAt > $1.modifiedAt }
        case .nameAsc: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    public var selectedLargeFiles: [LargeFileItem] {
        largeFiles.filter(\.isSelected)
    }

    public var selectedLargeFilesBytes: Int64 {
        selectedLargeFiles.reduce(0) { $0 + $1.size }
    }

    public var filteredApps: [InstalledAppItem] {
        let query = appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = installedApps.filter { app in
            if query.isEmpty { return true }
            return app.name.lowercased().contains(query)
                || (app.bundleId?.lowercased().contains(query) ?? false)
        }
        switch appSortOrder {
        case .sizeDesc: return filtered.sorted { $0.size > $1.size }
        case .nameAsc: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .versionDesc: return filtered.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
        }
    }

    // MARK: - Storage Analysis

    public func refreshStorage() {
        storageTask?.cancel()
        isAnalyzingStorage = true
        let recoverable = totalRecoverableBytes
        storageTask = Task.detached(priority: .utility) {
            let overview = StorageAnalyzer.analyze(estimatedRecoverableBytes: recoverable)
            if Task.isCancelled { return }
            await MainActor.run {
                self.storageOverview = overview
                self.isAnalyzingStorage = false
            }
        }
    }

    // MARK: - Junk Scanner

    public func startJunkScan() {
        junkTask?.cancel()
        isScanningJunk = true
        junkScanStatus = "Starting scan…"
        errorMessage = nil
        statusMessage = nil

        junkTask = Task.detached(priority: .utility) {
            let items = JunkScanner.scan { msg in
                Task { @MainActor in
                    self.junkScanStatus = msg
                }
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.junkItems = items
                self.isScanningJunk = false
                self.junkScanStatus = "Found \(items.count) items (\(ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.size }, countStyle: .file)))"
                self.refreshStorage()
            }
        }
    }

    public func cancelJunkScan() {
        junkTask?.cancel()
        junkTask = nil
        isScanningJunk = false
        junkScanStatus = "Scan cancelled"
    }

    public func toggleJunkSelection(id: String) {
        if let idx = junkItems.firstIndex(where: { $0.id == id }) {
            junkItems[idx].isSelected.toggle()
        }
    }

    public func setCategorySelection(_ category: JunkCategory, selected: Bool) {
        for idx in junkItems.indices where junkItems[idx].category == category {
            junkItems[idx].isSelected = selected
        }
    }

    public func cleanSelectedJunk() {
        let targets = selectedJunkItems
        guard !targets.isEmpty else { return }
        statusMessage = nil
        errorMessage = nil

        Task.detached(priority: .userInitiated) {
            let report = JunkScanner.clean(items: targets)
            await MainActor.run {
                let trashedPaths = Set(targets.map(\.id))
                self.junkItems.removeAll { item in
                    trashedPaths.contains(item.id) && !FileManager.default.fileExists(atPath: item.url.path)
                }
                self.applyReport(report, actionName: "Moved junk items to Trash")
                self.refreshStorage()
            }
        }
    }

    // MARK: - Large File Finder

    public func startLargeFileScan() {
        largeFileTask?.cancel()
        isScanningLargeFiles = true
        largeFilesScanStatus = "Scanning home folder…"
        errorMessage = nil
        statusMessage = nil

        // Always scan >= 100 MB so threshold pills switch instantaneously without re-scanning
        largeFileTask = Task.detached(priority: .utility) {
            let found = LargeFileFinder.scan(minimumBytes: LargeFileThreshold.mb100.rawValue) { msg in
                Task { @MainActor in
                    self.largeFilesScanStatus = msg
                }
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.largeFiles = found
                self.isScanningLargeFiles = false
                self.largeFilesScanStatus = "Found \(found.count) files ≥ 100 MB"
            }
        }
    }

    public func cancelLargeFileScan() {
        largeFileTask?.cancel()
        largeFileTask = nil
        isScanningLargeFiles = false
        largeFilesScanStatus = "Scan cancelled"
    }

    public func toggleLargeFileSelection(id: String) {
        if let idx = largeFiles.firstIndex(where: { $0.id == id }) {
            largeFiles[idx].isSelected.toggle()
        }
    }

    public func trashSelectedLargeFiles() {
        let targets = selectedLargeFiles
        guard !targets.isEmpty else { return }
        statusMessage = nil
        errorMessage = nil

        Task.detached(priority: .userInitiated) {
            let report = LargeFileFinder.moveToTrash(items: targets)
            await MainActor.run {
                self.largeFiles.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
                self.applyReport(report, actionName: "Moved large files to Trash")
                self.refreshStorage()
            }
        }
    }

    // MARK: - Installed Applications

    public func startAppsScan() {
        appsTask?.cancel()
        isScanningApps = true
        appsScanStatus = "Scanning Applications…"
        errorMessage = nil

        appsTask = Task.detached(priority: .utility) {
            let apps = InstalledAppsManager.scanInstalledApps { msg in
                Task { @MainActor in
                    self.appsScanStatus = msg
                }
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.installedApps = apps
                self.isScanningApps = false
                self.appsScanStatus = "\(apps.count) installed applications"
            }
        }
    }

    public func cancelAppsScan() {
        appsTask?.cancel()
        appsTask = nil
        isScanningApps = false
        appsScanStatus = "Scan cancelled"
    }

    public func commitRenameApp() {
        guard let app = appToRename else { return }
        let newName = renameDraft
        appToRename = nil
        statusMessage = nil
        errorMessage = nil

        do {
            let newURL = try InstalledAppsManager.renameApp(app, to: newName)
            statusMessage = "Renamed \(app.name) to \(newURL.deletingPathExtension().lastPathComponent)"
            startAppsScan()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func commitUninstallApp() {
        guard let app = appToUninstall else { return }
        let includeSupport = includeSupportFilesOnUninstall
        appToUninstall = nil
        statusMessage = nil
        errorMessage = nil

        Task.detached(priority: .userInitiated) {
            do {
                let report = try InstalledAppsManager.uninstallApp(app, includeSupportFiles: includeSupport)
                await MainActor.run {
                    self.applyReport(report, actionName: "Moved \(app.name) to Trash")
                    self.startAppsScan()
                    self.refreshStorage()
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Helpers

    private func applyReport(_ report: CleanOperationReport, actionName: String) {
        if report.trashedCount > 0 {
            let freed = ByteCountFormatter.string(fromByteCount: report.freedBytes, countStyle: .file)
            statusMessage = "\(actionName): \(report.trashedCount) item(s), \(freed) freed."
        }
        if !report.failures.isEmpty {
            errorMessage = report.failures.joined(separator: "\n")
        }
    }
}
