import SwiftUI
import AppKit

public struct ServicesView: View {
    @ObservedObject var services: ServicesCoordinator
    @ObservedObject var portManager: PortManagerCoordinator

    public init(services: ServicesCoordinator) {
        self.services = services
        self.portManager = services.portManager
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            if let msg = portManager.statusMessage {
                bannerView(text: msg, isError: false) { portManager.statusMessage = nil }
            }
            if let err = portManager.errorMessage {
                bannerView(text: err, isError: true) { portManager.errorMessage = nil }
            }

            if services.selectedSubTab == .menuBarMonitor {
                menuBarCustomizationSection
            } else {
                overviewAndPortsSection
            }
        }
        .onAppear {
            services.setServicesViewVisible(true)
        }
        .onDisappear {
            services.setServicesViewVisible(false)
        }
        .onChange(of: portManager.stateFilter) { _, _ in
            portManager.refreshPorts()
        }
        .sheet(isPresented: $services.showAllThermalSensors) {
            if let snap = services.hardwareSnapshot {
                ThermalSensorsSheet(thermals: snap.thermals) {
                    services.showAllThermalSensors = false
                }
            }
        }
        .alert(
            "Terminate Process to Release Port?",
            isPresented: Binding(
                get: { portManager.pendingTermination != nil },
                set: { if !$0 { portManager.pendingTermination = nil } }
            ),
            presenting: portManager.pendingTermination
        ) { _ in
            Button("Cancel", role: .cancel) {
                portManager.pendingTermination = nil
            }
            Button("Terminate (Graceful)", role: .destructive) {
                portManager.confirmTerminate(force: false)
            }
            Button("Force Kill", role: .destructive) {
                portManager.confirmTerminate(force: true)
            }
        } message: { entry in
            Text("Terminate \(entry.applicationName) (\(entry.processName), PID \(entry.pid)) listening on \(entry.portProtocol) port \(entry.port)? Unsaved work in that process may be lost.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Services")
                    .font(.title2.bold())
                Text("Real-time hardware telemetry, menu bar monitor & active ports")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("", selection: $services.selectedSubTab) {
                ForEach(ServicesSubTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 260)

            if services.isRefreshingHardware || portManager.isRefreshing {
                ProgressView().controlSize(.small)
            }

            Toggle("Menu Bar", isOn: Binding(
                get: { services.menuBarPrefs.isMonitorEnabled },
                set: { services.setMenuBarMonitorEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.caption)
            .help("Show or hide OneMac System Monitor in macOS Menu Bar")

            Toggle("Live", isOn: $services.liveMonitoringEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.caption)

            Button {
                services.refreshAll()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Tab 1: Device Monitoring & Ports

    private var overviewAndPortsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let snap = services.hardwareSnapshot {
                hardwareDashboardGrid(snap)
            } else {
                ProgressView("Reading hardware sensors…")
                    .frame(maxWidth: .infinity, minHeight: 110)
            }

            Divider()

            portManagementSection
        }
    }

    private func hardwareDashboardGrid(_ snap: HardwareSnapshot) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                cpuCard(snap.cpu)
                gpuCard(snap.gpu)
                ramCard(snap.ram)
                storageCard(snap.storage)
            }
            HStack(spacing: 10) {
                batteryCard(snap.battery)
                thermalCard(snap.thermals)
                networkCard(snap.network)
            }
        }
    }

    private func cpuCard(_ cpu: CpuMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("CPU", systemImage: "cpu")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if cpu.isSupported {
                    Text(String(format: "%.1f%%", cpu.usagePercent))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(usageTint(cpu.usagePercent))
                } else {
                    Text("Unsupported")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if cpu.isSupported {
                ProgressView(value: min(max(cpu.usagePercent / 100.0, 0), 1))
                    .tint(usageTint(cpu.usagePercent))
            }

            Text(cpu.brandName)
                .font(.caption.weight(.medium))
                .lineLimit(1)

            HStack {
                if let p = cpu.performanceCores, let e = cpu.efficiencyCores {
                    Text("\(cpu.totalCores)C (\(p)P+\(e)E)")
                } else {
                    Text("\(cpu.totalCores) cores")
                }
                Spacer()
                Text(String(format: "Load %.2f", cpu.loadAverage1m))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func gpuCard(_ gpu: GpuMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("GPU", systemImage: "cube.transparent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if gpu.isSupported, let usage = gpu.usagePercent {
                    Text(String(format: "%.0f%%", usage))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(usageTint(usage))
                } else {
                    Text("Unsupported")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if gpu.isSupported, let usage = gpu.usagePercent {
                ProgressView(value: min(max(usage / 100.0, 0), 1))
                    .tint(usageTint(usage))
            }

            Text(gpu.modelName ?? "Graphics Processor")
                .font(.caption.weight(.medium))
                .lineLimit(1)

            HStack {
                if let r = gpu.rendererUtilizationPercent {
                    Text(String(format: "Render %.0f%%", r))
                } else {
                    Text(gpu.isSupported ? "Active" : "No telemetry")
                }
                Spacer()
                if let mem = gpu.inUseMemoryBytes {
                    Text(formatUnsignedBytes(mem))
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func ramCard(_ ram: RamMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("RAM", systemImage: "memorychip")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if ram.isSupported {
                    Text(String(format: "%.1f%%", ram.usagePercent))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(usageTint(ram.usagePercent))
                } else {
                    Text("Unsupported")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if ram.isSupported {
                ProgressView(value: min(max(ram.usagePercent / 100.0, 0), 1))
                    .tint(usageTint(ram.usagePercent))
            }

            Text("\(formatUnsignedBytes(ram.usedBytes)) / \(formatUnsignedBytes(ram.totalBytes))")
                .font(.caption.weight(.medium).monospacedDigit())
                .lineLimit(1)

            HStack {
                Text("Used: \(formatUnsignedBytes(ram.usedBytes))")
                Spacer()
                Text("Free: \(formatUnsignedBytes(ram.freeBytes))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func storageCard(_ storage: StorageMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Disk", systemImage: "internaldrive")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if storage.isSupported {
                    Text(String(format: "%.1f%%", storage.usagePercent))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(usageTint(storage.usagePercent))
                } else {
                    Text("Unsupported")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if storage.isSupported {
                ProgressView(value: min(max(storage.usagePercent / 100.0, 0), 1))
                    .tint(usageTint(storage.usagePercent))
            }

            Text(storage.isSupported ? "\(formatBytes(storage.usedBytes)) / \(formatBytes(storage.totalBytes))" : "Volume unavailable")
                .font(.caption.weight(.medium).monospacedDigit())
                .lineLimit(1)

            HStack {
                Text("Used: \(formatBytes(storage.usedBytes))")
                Spacer()
                Text("Free: \(formatBytes(storage.availableBytes))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func batteryCard(_ battery: BatteryMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Battery", systemImage: battery.isCharging ? "battery.100.bolt" : "battery.75")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if battery.isPresent, let pct = battery.chargePercent {
                    Text("\(pct)%")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(battery.isCharging ? .green : (pct < 20 ? .red : .primary))
                } else {
                    Text("Unsupported")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if battery.isPresent {
                ProgressView(value: Double(battery.chargePercent ?? 0) / 100.0)
                    .tint(battery.isCharging ? .green : .blue)

                HStack {
                    Text(battery.isCharging ? "Charging" : (battery.isExternalPowerConnected ? "Plugged In" : "On Battery"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(battery.isCharging ? .green : .secondary)
                    Spacer()
                    if let health = battery.healthPercent {
                        Text(String(format: "Health %.0f%%", health))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    if let cycles = battery.cycleCount {
                        Text("Cycles: \(cycles)")
                    }
                    Spacer()
                    if let temp = battery.temperatureCelsius {
                        Text(String(format: "%.1f °C", temp))
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text("No internal battery detected (Desktop Mac)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func thermalCard(_ thermals: ThermalMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Temperatures", systemImage: "thermometer.medium")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(thermals.thermalStateLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(thermalStateColor(thermals.thermalStateLabel).opacity(0.16), in: Capsule())
                    .foregroundStyle(thermalStateColor(thermals.thermalStateLabel))
            }

            HStack(spacing: 12) {
                thermalMetricColumn(title: "CPU", celsius: thermals.cpuCelsius)
                thermalMetricColumn(title: "GPU", celsius: thermals.gpuCelsius)
                thermalMetricColumn(title: "SSD", celsius: thermals.ssdCelsius)
                thermalMetricColumn(title: "Bat", celsius: thermals.batteryCelsius)
            }

            HStack {
                Text("\(thermals.sensors.count) active sensors")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !thermals.sensors.isEmpty {
                    Button("View All Sensors") {
                        services.showAllThermalSensors = true
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func networkCard(_ network: NetworkMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Network Speed", systemImage: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if network.isSupported {
                    Text(network.primaryInterface ?? "Active")
                        .font(.caption2.monospaced().weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                        .foregroundStyle(.blue)
                } else {
                    Text("Unsupported")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            if network.isSupported {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("↓ \(MenuBarMetricFormatter.compactRatePerSec(network.downloadBytesPerSec))")
                            .font(.callout.bold().monospacedDigit())
                            .foregroundStyle(.blue)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Upload")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("↑ \(MenuBarMetricFormatter.compactRatePerSec(network.uploadBytesPerSec))")
                            .font(.callout.bold().monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }

                HStack {
                    Text("Total RX: \(formatUnsignedBytes(network.totalReceivedBytes))")
                    Spacer()
                    Text("TX: \(formatUnsignedBytes(network.totalSentBytes))")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text("No active network interface detected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func thermalMetricColumn(title: String, celsius: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let c = celsius {
                Text(String(format: "%.1f°C", c))
                    .font(.callout.bold().monospacedDigit())
                    .foregroundStyle(tempTint(c))
            } else {
                Text("N/A")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Tab 2: Menu Bar Monitor Customization

    private var menuBarCustomizationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Controls Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("macOS Menu Bar Monitor")
                            .font(.headline)
                        Text("Choose which real-time system metrics appear in the macOS menu bar and customize their display order.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset Default Order") {
                        services.resetMenuBarDefaults()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()

                HStack(spacing: 20) {
                    Toggle("Show OneMac Monitor in Menu Bar", isOn: Binding(
                        get: { services.menuBarPrefs.isMonitorEnabled },
                        set: { services.setMenuBarMonitorEnabled($0) }
                    ))
                    .toggleStyle(.switch)

                    Toggle("Show Text Labels (e.g. CPU / RAM)", isOn: Binding(
                        get: { services.menuBarPrefs.showMetricLabels },
                        set: { services.menuBarPrefs.showMetricLabels = $0 }
                    ))
                    .toggleStyle(.switch)
                    .disabled(!services.menuBarPrefs.isMonitorEnabled)

                    Spacer()

                    HStack(spacing: 6) {
                        Text("Update:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("", selection: Binding(
                            get: { services.menuBarPrefs.refreshIntervalSeconds },
                            set: { services.menuBarPrefs.refreshIntervalSeconds = $0 }
                        )) {
                            Text("1s").tag(1.0)
                            Text("2s").tag(2.0)
                            Text("5s").tag(5.0)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 130)
                    }
                }
                .font(.subheadline)
            }
            .padding(14)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

            // Live Menu Bar Preview Strip
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Live Menu Bar Preview")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(services.menuBarPrefs.enabledMetrics.count) of \(services.menuBarPrefs.items.count) metrics visible")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    if !services.menuBarPrefs.isMonitorEnabled {
                        Label("OneMac Menu Bar Monitor is hidden", systemImage: "eye.slash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        let segs = MenuBarMetricFormatter.segments(
                            for: services.menuBarPrefs,
                            snapshot: services.hardwareSnapshot
                        )
                        if segs.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles.rectangle.stack")
                                Text("Icon Only Mode")
                            }
                            .font(.caption.weight(.medium))
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(segs, id: \.kind) { seg in
                                        HStack(spacing: 4) {
                                            Image(systemName: seg.symbolName)
                                                .font(.caption)
                                            Text(seg.text)
                                                .font(.caption.monospacedDigit().weight(.medium))
                                        }
                                        .foregroundStyle(seg.isSupported ? Color.primary : Color.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
                )

                Text("Unavailable metrics automatically display N/A or Unsupported instead of synthetic values. Compact mode keeps items concise alongside the MacBook notch.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

            // Individual Toggles + Reorderable Metrics List
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Displayed Metrics & Order")
                        .font(.headline)
                    Spacer()
                    Text("Drag rows or use arrows to reorder")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                List {
                    ForEach(Array(services.menuBarPrefs.items.enumerated()), id: \.element.id) { index, item in
                        let summary = MenuBarMetricFormatter.liveValueSummary(
                            for: item.kind,
                            snapshot: services.hardwareSnapshot
                        )
                        HStack(spacing: 12) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.tertiary)

                            Image(systemName: item.kind.symbolName)
                                .frame(width: 20)
                                .foregroundStyle(item.isEnabled ? Color.accentColor : Color.secondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.kind.displayName)
                                    .font(.body.weight(.medium))
                                Text(summary.text)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(summary.isSupported ? Color.secondary : Color.orange)
                            }

                            Spacer()

                            if !summary.isSupported {
                                Text("Unsupported")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.orange)
                            }

                            HStack(spacing: 4) {
                                Button {
                                    services.moveMetric(item.kind, delta: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(index == 0)
                                .help("Move Left in Menu Bar")

                                Button {
                                    services.moveMetric(item.kind, delta: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(index == services.menuBarPrefs.items.count - 1)
                                .help("Move Right in Menu Bar")
                            }

                            Toggle("", isOn: Binding(
                                get: { item.isEnabled },
                                set: { services.toggleMetric(item.kind, enabled: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        .padding(.vertical, 4)
                    }
                    .onMove { source, destination in
                        services.moveMetrics(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: - Port Management

    private var portManagementSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Active & Listening Ports")
                    .font(.headline)
                Spacer()
                portBadge(label: "Visible", value: "\(portManager.filteredPorts.count)", color: .primary)
                portBadge(label: "TCP Listen", value: "\(portManager.listeningTcpCount)", color: .blue)
                portBadge(label: "UDP", value: "\(portManager.udpCount)", color: .teal)
                portBadge(label: "Apps", value: "\(portManager.uniqueAppCount)", color: .purple)
            }

            HStack(spacing: 10) {
                TextField("Search by port, app name, process, PID, or IP…", text: $portManager.searchQuery)
                    .textFieldStyle(.roundedBorder)

                Picker("Protocol", selection: $portManager.protocolFilter) {
                    ForEach(PortProtocolFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 165)

                Picker("Scope", selection: $portManager.stateFilter) {
                    ForEach(PortStateFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 165)

                Picker("Sort", selection: $portManager.sortOrder) {
                    ForEach(PortSortOrder.allCases) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .frame(width: 145)

                Toggle("User Apps Only", isOn: $portManager.hideSystemProcesses)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }

            if portManager.filteredPorts.isEmpty && !portManager.isRefreshing {
                ContentUnavailableView(
                    "No Matching Ports",
                    systemImage: "network.slash",
                    description: Text("No active ports match your current search or protocol filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(portManager.filteredPorts) { entry in
                    HStack(spacing: 12) {
                        Image(nsImage: portManager.icon(for: entry))
                            .resizable()
                            .frame(width: 28, height: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(":\(entry.port)")
                                    .font(.body.bold().monospacedDigit())
                                Text(entry.portProtocol)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        (entry.portProtocol == "TCP" ? Color.blue : Color.teal).opacity(0.16),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(entry.portProtocol == "TCP" ? .blue : .teal)
                                Text(entry.state)
                                    .font(.caption2)
                                    .foregroundStyle(entry.state == "LISTEN" ? .green : .secondary)
                            }
                            Text("\(entry.localAddress) (\(entry.ipVersion))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(width: 205, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.applicationName)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                if entry.isSystemProtected {
                                    Text("System")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                if entry.isSelfProcess {
                                    Text("OneMac")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.blue.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.blue)
                                }
                            }
                            Text("Process: \(entry.processName) • PID \(entry.pid)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if entry.executablePath != nil {
                            Button {
                                portManager.revealProcessExecutable(entry)
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal Binary in Finder")
                        }

                        if entry.isSystemProtected || entry.isSelfProcess {
                            Button("Protected") {}
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(true)
                                .help(entry.isSelfProcess
                                    ? "OneMac cannot terminate itself"
                                    : "Critical macOS system process is protected")
                        } else {
                            Button(role: .destructive) {
                                portManager.pendingTermination = entry
                            } label: {
                                Label("Release Port", systemImage: "xmark.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
    }

    private func portBadge(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .bold()
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.10), in: Capsule())
    }

    private func bannerView(text: String, isError: Bool, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption)
                .lineLimit(3)
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(10)
        .background(
            (isError ? Color.red : Color.green).opacity(0.12),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    // MARK: - Formatting & Colors

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatUnsignedBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))), countStyle: .memory)
    }

    private func usageTint(_ percent: Double) -> Color {
        if percent >= 85 { return .red }
        if percent >= 65 { return .orange }
        return .blue
    }

    private func tempTint(_ celsius: Double) -> Color {
        if celsius >= 88 { return .red }
        if celsius >= 72 { return .orange }
        return .green
    }

    private func thermalStateColor(_ label: String) -> Color {
        switch label {
        case "Critical", "Serious": return .red
        case "Fair": return .orange
        default: return .green
        }
    }
}

private struct ThermalSensorsSheet: View {
    let thermals: ThermalMetrics
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Hardware Thermal Sensors")
                    .font(.headline)
                Spacer()
                Button("Done", action: onClose)
                    .buttonStyle(.borderedProminent)
            }

            List(thermals.sensors) { sensor in
                HStack {
                    Text(sensor.category)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                        .frame(width: 68, alignment: .leading)
                    Text(sensor.name)
                        .font(.body)
                    Spacer()
                    Text(String(format: "%.1f °C", sensor.celsius))
                        .font(.callout.bold().monospacedDigit())
                        .foregroundStyle(sensor.celsius >= 85 ? .red : (sensor.celsius >= 70 ? .orange : .primary))
                }
            }
            .listStyle(.inset)
        }
        .padding(18)
        .frame(width: 480, height: 420)
    }
}
