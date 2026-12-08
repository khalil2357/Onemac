import Foundation
import SwiftUI

public enum ServicesSubTab: Int, CaseIterable, Identifiable, Sendable {
    case overviewAndPorts = 0
    case menuBarMonitor = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .overviewAndPorts: return "Monitor & Ports"
        case .menuBarMonitor: return "Menu Bar Monitor"
        }
    }
}

@MainActor
public final class ServicesCoordinator: ObservableObject {
    @Published public var hardwareSnapshot: HardwareSnapshot?
    @Published public var isRefreshingHardware = false
    @Published public var showAllThermalSensors = false
    @Published public var liveMonitoringEnabled = true {
        didSet { reconcileMonitoringLoop() }
    }
    @Published public var selectedSubTab: ServicesSubTab = .overviewAndPorts
    @Published public var menuBarPrefs: MenuBarMonitorPreferences {
        didSet {
            guard menuBarPrefs != oldValue else { return }
            menuBarPrefs.save(to: defaults, key: prefsStorageKey)
            reconcileMonitoringLoop()
            if menuBarPrefs.isMonitorEnabled {
                refreshHardware(includeAll: isServicesViewVisible || isMenuBarPopoverVisible)
            }
        }
    }

    @Published public private(set) var isServicesViewVisible = false
    @Published public private(set) var isMenuBarPopoverVisible = false

    public let portManager: PortManagerCoordinator
    private let hardwareMonitor = HardwareMonitorService()
    private let defaults: UserDefaults
    private let prefsStorageKey: String

    private var liveLoopTask: Task<Void, Never>?
    private var hardwareTask: Task<Void, Never>?
    private var hasPrimedDeltas = false

    public init(
        portManager: PortManagerCoordinator = PortManagerCoordinator(),
        defaults: UserDefaults = .standard,
        prefsStorageKey: String = MenuBarMonitorPreferences.defaultStorageKey
    ) {
        self.portManager = portManager
        self.defaults = defaults
        self.prefsStorageKey = prefsStorageKey
        self.menuBarPrefs = MenuBarMonitorPreferences.load(from: defaults, key: prefsStorageKey)
    }

    public func setServicesViewVisible(_ visible: Bool) {
        isServicesViewVisible = visible
        if visible {
            refreshAll()
        }
        reconcileMonitoringLoop()
    }

    public func setMenuBarPopoverVisible(_ visible: Bool) {
        isMenuBarPopoverVisible = visible
        if visible {
            refreshHardware(includeAll: true)
        }
        reconcileMonitoringLoop()
    }

    public func startMenuBarMonitoringIfNeeded() {
        if menuBarPrefs.isMonitorEnabled {
            refreshHardware(includeAll: false)
        }
        reconcileMonitoringLoop()
    }

    public func startLiveMonitoring() {
        setServicesViewVisible(true)
    }

    public func stopLiveMonitoring() {
        setServicesViewVisible(false)
    }

    // MARK: - Menu Bar Customization Actions

    public func setMenuBarMonitorEnabled(_ enabled: Bool) {
        menuBarPrefs.isMonitorEnabled = enabled
    }

    public func toggleMetric(_ kind: MenuBarMetricKind, enabled: Bool) {
        menuBarPrefs.setEnabled(kind, enabled: enabled)
    }

    public func moveMetrics(fromOffsets source: IndexSet, toOffset destination: Int) {
        menuBarPrefs.moveMetrics(fromOffsets: source, toOffset: destination)
    }

    public func moveMetric(_ kind: MenuBarMetricKind, delta: Int) {
        menuBarPrefs.moveMetric(kind, delta: delta)
    }

    public func resetMenuBarDefaults() {
        menuBarPrefs.resetDefaults()
    }

    // MARK: - Refresh & Low-Overhead Scheduling

    public func refreshAll() {
        refreshHardware(includeAll: true)
        portManager.refreshPorts()
    }

    public func refreshHardware(includeAll: Bool = false) {
        let needsDetail = includeAll || isServicesViewVisible || isMenuBarPopoverVisible
        let options = menuBarPrefs.samplingOptions(includeAllForDetail: needsDetail)

        hardwareTask?.cancel()
        isRefreshingHardware = true
        let monitor = hardwareMonitor
        let shouldPrimeFollowUp = !hasPrimedDeltas

        hardwareTask = Task.detached(priority: .utility) {
            let snapshot = monitor.collectSnapshot(options: options)
            if Task.isCancelled { return }
            await MainActor.run {
                self.hardwareSnapshot = snapshot
                self.isRefreshingHardware = false
                self.hasPrimedDeltas = true
            }
            if shouldPrimeFollowUp {
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
                let deltaSnap = monitor.collectSnapshot(options: options)
                if Task.isCancelled { return }
                await MainActor.run {
                    self.hardwareSnapshot = deltaSnap
                }
            }
        }
    }

    private func reconcileMonitoringLoop() {
        let shouldPollHardware = (isServicesViewVisible && liveMonitoringEnabled)
            || menuBarPrefs.isMonitorEnabled
            || isMenuBarPopoverVisible

        guard shouldPollHardware else {
            liveLoopTask?.cancel()
            liveLoopTask = nil
            return
        }

        if liveLoopTask != nil {
            return
        }

        liveLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let intervalSeconds: Double = {
                    if self.isServicesViewVisible || self.isMenuBarPopoverVisible {
                        return min(2.0, self.menuBarPrefs.refreshIntervalSeconds)
                    }
                    return max(1.0, self.menuBarPrefs.refreshIntervalSeconds)
                }()
                let nanos = UInt64(intervalSeconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                if Task.isCancelled { break }

                let stillNeeded = (self.isServicesViewVisible && self.liveMonitoringEnabled)
                    || self.menuBarPrefs.isMonitorEnabled
                    || self.isMenuBarPopoverVisible
                guard stillNeeded else { break }

                let includeAll = self.isServicesViewVisible || self.isMenuBarPopoverVisible
                self.refreshHardware(includeAll: includeAll)

                if self.isServicesViewVisible && self.liveMonitoringEnabled && !self.portManager.isRefreshing {
                    self.portManager.refreshPorts()
                }
            }
            self?.liveLoopTask = nil
        }
    }
}
