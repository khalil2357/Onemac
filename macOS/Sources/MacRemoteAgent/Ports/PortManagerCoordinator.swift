import Foundation
import SwiftUI
import AppKit

@MainActor
public final class PortManagerCoordinator: ObservableObject {
    @Published public var ports: [PortEntry] = []
    @Published public var isRefreshing = false
    @Published public var autoRefreshEnabled = true
    @Published public var lastUpdatedAt: Date? = nil

    @Published public var searchQuery = ""
    @Published public var protocolFilter: PortProtocolFilter = .all
    @Published public var stateFilter: PortStateFilter = .listening
    @Published public var sortOrder: PortSortOrder = .portAsc
    @Published public var hideSystemProcesses = false

    @Published public var pendingTermination: PortEntry? = nil
    @Published public var statusMessage: String? = nil
    @Published public var errorMessage: String? = nil

    private var refreshTask: Task<Void, Never>?
    private var autoRefreshTimerTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]

    public init() {}

    public func icon(for entry: PortEntry) -> NSImage {
        let cacheKey = entry.bundleId ?? entry.executablePath ?? entry.processName
        if let cached = iconCache[cacheKey] {
            return cached
        }
        let resolved: NSImage
        if let app = NSRunningApplication(processIdentifier: entry.pid), let appIcon = app.icon {
            resolved = appIcon
        } else if let path = entry.executablePath {
            var url = URL(fileURLWithPath: path)
            while url.path != "/" && url.pathExtension.lowercased() != "app" {
                url.deleteLastPathComponent()
            }
            if url.pathExtension.lowercased() == "app" {
                resolved = NSWorkspace.shared.icon(forFile: url.path)
            } else if FileManager.default.fileExists(atPath: path) {
                resolved = NSWorkspace.shared.icon(forFile: path)
            } else {
                resolved = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil) ?? NSImage()
            }
        } else {
            resolved = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[cacheKey] = resolved
        return resolved
    }

    public var filteredPorts: [PortEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = ports.filter { entry in
            if hideSystemProcesses && entry.isSystemProtected { return false }
            switch protocolFilter {
            case .all: break
            case .tcp: if entry.portProtocol != "TCP" { return false }
            case .udp: if entry.portProtocol != "UDP" { return false }
            }
            if query.isEmpty { return true }
            return String(entry.port).contains(query)
                || String(entry.pid).contains(query)
                || entry.processName.lowercased().contains(query)
                || entry.applicationName.lowercased().contains(query)
                || entry.localAddress.lowercased().contains(query)
                || entry.portProtocol.lowercased().contains(query)
                || (entry.bundleId?.lowercased().contains(query) ?? false)
        }

        switch sortOrder {
        case .portAsc:
            return filtered.sorted {
                if $0.port != $1.port { return $0.port < $1.port }
                return $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending
            }
        case .portDesc:
            return filtered.sorted {
                if $0.port != $1.port { return $0.port > $1.port }
                return $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending
            }
        case .processAsc:
            return filtered.sorted {
                $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending
            }
        case .pidAsc:
            return filtered.sorted { $0.pid < $1.pid }
        }
    }

    public var listeningTcpCount: Int {
        ports.filter { $0.portProtocol == "TCP" && $0.state == "LISTEN" }.count
    }

    public var udpCount: Int {
        ports.filter { $0.portProtocol == "UDP" }.count
    }

    public var uniqueAppCount: Int {
        Set(ports.map(\.applicationName)).count
    }

    public func refreshPorts() {
        refreshTask?.cancel()
        isRefreshing = true
        let includeAll = (stateFilter == .allActive)

        refreshTask = Task.detached(priority: .utility) {
            let scanned = PortManagerService.listPorts(includeAllStates: includeAll)
            if Task.isCancelled { return }
            await MainActor.run {
                if self.ports != scanned {
                    self.ports = scanned
                }
                self.isRefreshing = false
                self.lastUpdatedAt = Date()
            }
        }
    }

    public func startAutoRefresh() {
        autoRefreshTimerTask?.cancel()
        refreshPorts()
        autoRefreshTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if Task.isCancelled { break }
                guard let self else { break }
                if self.autoRefreshEnabled && !self.isRefreshing {
                    self.refreshPorts()
                }
            }
        }
    }

    public func stopAutoRefresh() {
        autoRefreshTimerTask?.cancel()
        autoRefreshTimerTask = nil
    }

    public func revealProcessExecutable(_ entry: PortEntry) {
        if let path = entry.executablePath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    public func confirmTerminate(force: Bool = false) {
        guard let entry = pendingTermination else { return }
        pendingTermination = nil
        statusMessage = nil
        errorMessage = nil

        do {
            try PortManagerService.terminateProcess(pid: entry.pid, processName: entry.processName, force: force)
            statusMessage = "Sent \(force ? "force quit" : "termination") signal to \(entry.applicationName) (PID \(entry.pid)) on port \(entry.port)."
            Task {
                try? await Task.sleep(nanoseconds: 400_000_000)
                self.refreshPorts()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
