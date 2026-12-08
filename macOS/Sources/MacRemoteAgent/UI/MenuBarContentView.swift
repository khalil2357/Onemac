import SwiftUI

public struct MenuBarContentView: View {
    @ObservedObject var coordinator: AgentCoordinator
    @ObservedObject var services: ServicesCoordinator

    private let onOpenDashboard: (() -> Void)?
    private let onDismissPopover: (() -> Void)?

    public init(
        coordinator: AgentCoordinator,
        onOpenDashboard: (() -> Void)? = nil,
        onDismissPopover: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.services = coordinator.services
        self.onOpenDashboard = onOpenDashboard
        self.onDismissPopover = onDismissPopover
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                MacRemoteLogo(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OneMac System Monitor")
                        .font(.subheadline.weight(.semibold))
                    if let snap = services.hardwareSnapshot {
                        Text(snap.cpu.brandName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Sampling real-time metrics…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    services.refreshHardware(includeAll: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Refresh Metrics")

                Button {
                    openServicesCustomization()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Customize Menu Bar Monitor in Services")
            }

            Divider()

            // Detailed Hardware Telemetry
            if let snap = services.hardwareSnapshot {
                telemetryRows(snap)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading hardware & kernel counters…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 18)
            }

            Divider()

            // Quick App Navigation
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    quickTabButton("Home", systemImage: "house.fill", isPrimary: true) {
                        openHomeScreen()
                    }
                    quickTabButton("Services", systemImage: "cpu", isPrimary: false) {
                        services.selectedSubTab = .overviewAndPorts
                        openSection(AgentCoordinator.servicesTab)
                    }
                    quickTabButton("Monitor", systemImage: "menubar.rectangle", isPrimary: false) {
                        openServicesCustomization()
                    }
                }

                HStack(spacing: 6) {
                    quickTabButton("Clean", systemImage: "sparkles", isPrimary: false) {
                        openSection(AgentCoordinator.cleanMyMacTab)
                    }
                    quickTabButton("GitHub", systemImage: "chevron.left.forwardslash.chevron.right", isPrimary: false) {
                        openSection(AgentCoordinator.githubTab)
                    }
                    quickTabButton("YouTube", systemImage: "play.rectangle.fill", isPrimary: false) {
                        openSection(AgentCoordinator.youtubeTab)
                    }
                }

                HStack(spacing: 6) {
                    quickTabButton("Projects", systemImage: "folder.badge.gearshape", isPrimary: false) {
                        openSection(AgentCoordinator.projectHubTab)
                    }
                    quickTabButton("Database", systemImage: "cylinder.split.1x2", isPrimary: false) {
                        openSection(AgentCoordinator.databaseTab)
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                Toggle("Launch at Startup", isOn: Binding(
                    get: { coordinator.launchAtLogin },
                    set: { coordinator.toggleLaunchAtLogin($0) }
                ))
                .font(.caption2)
                .controlSize(.mini)

                Spacer()

                Button("Hide Bar") {
                    services.setMenuBarMonitorEnabled(false)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .help("Hide OneMac System Monitor from Menu Bar (re-enable inside Services)")

                Button("Quit") {
                    onDismissPopover?()
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 340)
    }

    @ViewBuilder
    private func telemetryRows(_ snap: HardwareSnapshot) -> some View {
        VStack(spacing: 7) {
            // CPU & GPU
            HStack(spacing: 8) {
                metricTile(
                    title: "CPU",
                    symbol: "cpu",
                    primaryValue: snap.cpu.isSupported ? String(format: "%.1f%%", snap.cpu.usagePercent) : "Unsupported",
                    detail: snap.cpu.isSupported
                        ? String(format: "%d cores • Load %.2f", snap.cpu.totalCores, snap.cpu.loadAverage1m)
                        : "Kernel API unavailable",
                    progress: snap.cpu.isSupported ? snap.cpu.usagePercent / 100.0 : nil,
                    tint: tintForUsage(snap.cpu.usagePercent),
                    isSupported: snap.cpu.isSupported
                )

                metricTile(
                    title: "GPU",
                    symbol: "cube.transparent",
                    primaryValue: (snap.gpu.isSupported && snap.gpu.usagePercent != nil)
                        ? String(format: "%.0f%%", snap.gpu.usagePercent!)
                        : "Unsupported",
                    detail: {
                        if snap.gpu.isSupported {
                            if let mem = snap.gpu.inUseMemoryBytes {
                                return "\(snap.gpu.modelName ?? "GPU") • \(formatUnsignedMem(mem))"
                            }
                            return snap.gpu.modelName ?? "Active"
                        }
                        return snap.gpu.modelName ?? "Telemetry unavailable"
                    }(),
                    progress: snap.gpu.usagePercent.map { $0 / 100.0 },
                    tint: tintForUsage(snap.gpu.usagePercent ?? 0),
                    isSupported: snap.gpu.isSupported && snap.gpu.usagePercent != nil
                )
            }

            // RAM & Disk
            HStack(spacing: 8) {
                metricTile(
                    title: "RAM",
                    symbol: "memorychip",
                    primaryValue: snap.ram.isSupported ? String(format: "%.1f%%", snap.ram.usagePercent) : "Unsupported",
                    detail: snap.ram.isSupported
                        ? "\(formatUnsignedMem(snap.ram.usedBytes)) used • \(formatUnsignedMem(snap.ram.freeBytes)) free"
                        : "VM stats unavailable",
                    progress: snap.ram.isSupported ? snap.ram.usagePercent / 100.0 : nil,
                    tint: tintForUsage(snap.ram.usagePercent),
                    isSupported: snap.ram.isSupported
                )

                metricTile(
                    title: "Disk",
                    symbol: "internaldrive",
                    primaryValue: snap.storage.isSupported ? String(format: "%.1f%%", snap.storage.usagePercent) : "Unsupported",
                    detail: snap.storage.isSupported
                        ? "\(formatSignedDisk(snap.storage.availableBytes)) free of \(formatSignedDisk(snap.storage.totalBytes))"
                        : "Volume unavailable",
                    progress: snap.storage.isSupported ? snap.storage.usagePercent / 100.0 : nil,
                    tint: tintForUsage(snap.storage.usagePercent),
                    isSupported: snap.storage.isSupported
                )
            }

            // Temperatures & Battery
            HStack(spacing: 8) {
                let cpuTempText = snap.thermals.cpuCelsius.map { String(format: "%.1f°C", $0) } ?? "Unsupported"
                let gpuTempText = snap.thermals.gpuCelsius.map { String(format: "%.1f°C", $0) } ?? "Unsupported"
                let hasAnyTemp = snap.thermals.cpuCelsius != nil || snap.thermals.gpuCelsius != nil

                metricTile(
                    title: "Temp",
                    symbol: "thermometer.medium",
                    primaryValue: hasAnyTemp
                        ? (snap.thermals.cpuCelsius.map { String(format: "%.1f°C", $0) } ?? gpuTempText)
                        : "Unsupported",
                    detail: "CPU \(cpuTempText) • GPU \(gpuTempText)",
                    progress: nil,
                    tint: tintForTemp(snap.thermals.cpuCelsius ?? snap.thermals.gpuCelsius ?? 0),
                    isSupported: hasAnyTemp
                )

                metricTile(
                    title: "Battery",
                    symbol: snap.battery.isCharging ? "battery.100.bolt" : "battery.75",
                    primaryValue: (snap.battery.isPresent && snap.battery.chargePercent != nil)
                        ? "\(snap.battery.chargePercent!)%"
                        : "Unsupported",
                    detail: {
                        guard snap.battery.isPresent else { return "No internal battery" }
                        let state = snap.battery.isCharging
                            ? "Charging"
                            : (snap.battery.isExternalPowerConnected ? "Plugged In" : "On Battery")
                        if let health = snap.battery.healthPercent {
                            return String(format: "%@ • %.0f%% Health", state, health)
                        }
                        return state
                    }(),
                    progress: (snap.battery.isPresent && snap.battery.chargePercent != nil)
                        ? Double(snap.battery.chargePercent!) / 100.0
                        : nil,
                    tint: snap.battery.isCharging ? .green : ((snap.battery.chargePercent ?? 100) < 20 ? .red : .blue),
                    isSupported: snap.battery.isPresent && snap.battery.chargePercent != nil
                )
            }

            // Network Upload / Download row
            HStack(spacing: 10) {
                Label("Network", systemImage: "arrow.up.arrow.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if snap.network.isSupported {
                    HStack(spacing: 10) {
                        Text("↓ \(MenuBarMetricFormatter.compactRatePerSec(snap.network.downloadBytesPerSec))")
                            .foregroundStyle(.blue)
                        Text("↑ \(MenuBarMetricFormatter.compactRatePerSec(snap.network.uploadBytesPerSec))")
                            .foregroundStyle(.green)
                    }
                    .font(.caption.bold().monospacedDigit())

                    if let iface = snap.network.primaryInterface {
                        Text(iface)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Unsupported")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func metricTile(
        title: String,
        symbol: String,
        primaryValue: String,
        detail: String,
        progress: Double?,
        tint: Color,
        isSupported: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(primaryValue)
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(isSupported ? tint : .secondary)
            }

            if let progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .tint(tint)
                    .controlSize(.mini)
            }

            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    private func quickTabButton(
        _ title: String,
        systemImage: String,
        isPrimary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption2.weight(.medium))
                .frame(maxWidth: .infinity)
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .tint(isPrimary ? .accentColor : nil)
    }

    private func openServicesCustomization() {
        services.selectedSubTab = .menuBarMonitor
        openSection(AgentCoordinator.servicesTab)
    }

    private func openHomeScreen() {
        let wasVisible = coordinator.mainWindow?.isVisible == true
        if !wasVisible {
            coordinator.prepareFreshOpeningToHome()
        } else {
            coordinator.selectTab(AgentCoordinator.homeTab)
        }
        restoreOrOpenDashboard()
    }

    private func openSection(_ tab: Int) {
        coordinator.openingState.isFinished = true
        coordinator.selectTab(tab)
        restoreOrOpenDashboard()
    }

    private func restoreOrOpenDashboard() {
        onDismissPopover?()
        if let existing = coordinator.mainWindow
            ?? NSApp.windows.first(where: { $0.identifier?.rawValue == "OneMacDashboardWindow" }) {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.alphaValue = 1.0
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            onOpenDashboard?()
        }
    }

    private func formatUnsignedMem(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))), countStyle: .memory)
    }

    private func formatSignedDisk(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func tintForUsage(_ percent: Double) -> Color {
        if percent >= 85 { return .red }
        if percent >= 65 { return .orange }
        return .blue
    }

    private func tintForTemp(_ celsius: Double) -> Color {
        if celsius >= 88 { return .red }
        if celsius >= 72 { return .orange }
        return .green
    }
}
