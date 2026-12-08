import SwiftUI
import AppKit

public struct PortManagerView: View {
    @ObservedObject var coordinator: PortManagerCoordinator

    public init(coordinator: PortManagerCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            if let msg = coordinator.statusMessage {
                bannerView(text: msg, isError: false) { coordinator.statusMessage = nil }
            }
            if let err = coordinator.errorMessage {
                bannerView(text: err, isError: true) { coordinator.errorMessage = nil }
            }

            summaryRow
            filterBar
            portsList
        }
        .onAppear {
            coordinator.startAutoRefresh()
        }
        .onDisappear {
            coordinator.stopAutoRefresh()
        }
        .onChange(of: coordinator.stateFilter) { _, _ in
            coordinator.refreshPorts()
        }
        .alert(
            "Terminate Process to Release Port?",
            isPresented: Binding(
                get: { coordinator.pendingTermination != nil },
                set: { if !$0 { coordinator.pendingTermination = nil } }
            ),
            presenting: coordinator.pendingTermination
        ) { _ in
            Button("Cancel", role: .cancel) {
                coordinator.pendingTermination = nil
            }
            Button("Terminate (Graceful)", role: .destructive) {
                coordinator.confirmTerminate(force: false)
            }
            Button("Force Kill", role: .destructive) {
                coordinator.confirmTerminate(force: true)
            }
        } message: { entry in
            Text("Terminate \(entry.applicationName) (\(entry.processName), PID \(entry.pid)) listening on \(entry.portProtocol) port \(entry.port)? Unsaved work in that process may be lost.")
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Port Manager")
                    .font(.title2.bold())
                Text("Inspect active TCP/UDP ports, owning applications, and safely release blocked ports")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if coordinator.isRefreshing {
                ProgressView().controlSize(.small)
            }

            Toggle("Live (2.5s)", isOn: $coordinator.autoRefreshEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.caption)

            Button {
                coordinator.refreshPorts()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 10) {
            statCard(title: "Visible Ports", value: "\(coordinator.filteredPorts.count)", tint: .primary)
            statCard(title: "TCP Listening", value: "\(coordinator.listeningTcpCount)", tint: .blue)
            statCard(title: "UDP Active", value: "\(coordinator.udpCount)", tint: .teal)
            statCard(title: "Applications", value: "\(coordinator.uniqueAppCount)", tint: .purple)
        }
    }

    private func statCard(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            TextField("Search by port, app name, process, PID, or IP…", text: $coordinator.searchQuery)
                .textFieldStyle(.roundedBorder)

            Picker("Protocol", selection: $coordinator.protocolFilter) {
                ForEach(PortProtocolFilter.allCases) { f in
                    Text(f.rawValue).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 170)

            Picker("Scope", selection: $coordinator.stateFilter) {
                ForEach(PortStateFilter.allCases) { f in
                    Text(f.rawValue).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 170)

            Picker("Sort", selection: $coordinator.sortOrder) {
                ForEach(PortSortOrder.allCases) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .frame(width: 150)

            Toggle("User Apps Only", isOn: $coordinator.hideSystemProcesses)
                .toggleStyle(.checkbox)
                .font(.caption)
        }
    }

    @ViewBuilder
    private var portsList: some View {
        if coordinator.filteredPorts.isEmpty && !coordinator.isRefreshing {
            ContentUnavailableView(
                "No Matching Ports",
                systemImage: "network.slash",
                description: Text("No active ports match your current search or protocol filter.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(coordinator.filteredPorts) { entry in
                HStack(spacing: 12) {
                    Image(nsImage: coordinator.icon(for: entry))
                        .resizable()
                        .frame(width: 30, height: 30)

                    // Port & Protocol Badge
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
                    .frame(width: 210, alignment: .leading)

                    // Owning Application & Process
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
                            coordinator.revealProcessExecutable(entry)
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
                            coordinator.pendingTermination = entry
                        } label: {
                            Label("Release Port", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
        }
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
}
