import SwiftUI
import AppKit

public struct CleanMyMacView: View {
    @ObservedObject var cleaner: CleanerCoordinator

    public init(cleaner: CleanerCoordinator) {
        self.cleaner = cleaner
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerBar

            if let msg = cleaner.statusMessage {
                bannerView(text: msg, isError: false) { cleaner.statusMessage = nil }
            }
            if let err = cleaner.errorMessage {
                bannerView(text: err, isError: true) { cleaner.errorMessage = nil }
            }

            Group {
                switch cleaner.selectedTab {
                case .storage:
                    storageDashboardView
                case .junk:
                    junkScannerView
                case .largeFiles:
                    largeFileFinderView
                case .applications:
                    applicationsManagerView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if cleaner.storageOverview == nil && !cleaner.isAnalyzingStorage {
                cleaner.refreshStorage()
            }
        }
        .alert("Move Selected Junk to Trash?", isPresented: $cleaner.showCleanJunkConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) {
                cleaner.cleanSelectedJunk()
            }
        } message: {
            let size = ByteCountFormatter.string(fromByteCount: cleaner.selectedJunkBytes, countStyle: .file)
            Text("\(cleaner.selectedJunkItems.count) item(s) totaling \(size) will be moved to Trash.")
        }
        .alert("Move Selected Large Files to Trash?", isPresented: $cleaner.showTrashLargeFilesConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) {
                cleaner.trashSelectedLargeFiles()
            }
        } message: {
            let size = ByteCountFormatter.string(fromByteCount: cleaner.selectedLargeFilesBytes, countStyle: .file)
            Text("\(cleaner.selectedLargeFiles.count) file(s) totaling \(size) will be moved to Trash.")
        }
        .sheet(item: $cleaner.previewLargeFile) { file in
            LargeFilePreviewSheet(file: file) {
                cleaner.previewLargeFile = nil
            }
        }
        .sheet(item: $cleaner.appToRename) { app in
            RenameAppSheet(app: app, nameBinding: $cleaner.renameDraft) {
                cleaner.appToRename = nil
            } onConfirm: {
                cleaner.commitRenameApp()
            }
        }
        .sheet(item: $cleaner.appToUninstall) { app in
            UninstallAppSheet(
                app: app,
                includeSupportBinding: $cleaner.includeSupportFilesOnUninstall,
                onCancel: { cleaner.appToUninstall = nil },
                onConfirm: { cleaner.commitUninstallApp() }
            )
        }
    }

    private var headerBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Clean My Mac")
                    .font(.title2.bold())
                Text("Safe storage cleanup, large file inspection, and application management")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $cleaner.selectedTab) {
                ForEach(CleanerTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.iconName).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 440)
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

    // MARK: - D. Storage Dashboard

    private var storageDashboardView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Macintosh HD Storage")
                        .font(.headline)
                    Spacer()
                    if cleaner.isAnalyzingStorage {
                        ProgressView().controlSize(.small)
                    }
                    Button("Refresh Storage") {
                        cleaner.refreshStorage()
                    }
                    .buttonStyle(.bordered)
                }

                if let ov = cleaner.storageOverview {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            storageStatBox(title: "Total Capacity", bytes: ov.totalBytes, tint: .primary)
                            storageStatBox(title: "Used Space", bytes: ov.usedBytes, tint: .blue)
                            storageStatBox(title: "Available", bytes: ov.availableBytes, tint: .green)
                            storageStatBox(
                                title: "Est. Recoverable",
                                bytes: max(ov.recoverableBytes, cleaner.totalRecoverableBytes),
                                tint: .orange
                            )
                        }

                        // Segmented capacity bar
                        GeometryReader { geo in
                            HStack(spacing: 2) {
                                ForEach(ov.segments) { seg in
                                    let ratio = ov.totalBytes > 0 ? CGFloat(seg.bytes) / CGFloat(ov.totalBytes) : 0
                                    if ratio > 0.005 {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(segmentColor(seg.colorName))
                                            .frame(width: max(6, geo.size.width * ratio))
                                            .help("\(seg.title): \(formatBytes(seg.bytes))")
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(height: 18)
                            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .frame(height: 18)

                        // Legend + per-category progress bars
                        VStack(spacing: 10) {
                            ForEach(ov.segments) { seg in
                                let pct = ov.totalBytes > 0 ? Double(seg.bytes) / Double(ov.totalBytes) : 0
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(segmentColor(seg.colorName))
                                        .frame(width: 9, height: 9)
                                    Text(seg.title)
                                        .font(.subheadline)
                                        .frame(width: 170, alignment: .leading)
                                    ProgressView(value: min(max(pct, 0), 1))
                                        .tint(segmentColor(seg.colorName))
                                    Text(formatBytes(seg.bytes))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 85, alignment: .trailing)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(16)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))

                    HStack(spacing: 12) {
                        Button {
                            cleaner.selectedTab = .junk
                            cleaner.startJunkScan()
                        } label: {
                            Label("Scan Junk Files", systemImage: "sparkles")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            cleaner.selectedTab = .largeFiles
                            cleaner.startLargeFileScan()
                        } label: {
                            Label("Find Large Files", systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            cleaner.selectedTab = .applications
                            cleaner.startAppsScan()
                        } label: {
                            Label("Manage Applications", systemImage: "square.grid.2x2")
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    ProgressView("Analyzing disk storage…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                }
            }
        }
    }

    private func storageStatBox(title: String, bytes: Int64, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(formatBytes(bytes))
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func segmentColor(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "orange": return .orange
        case "purple": return .purple
        case "teal": return .teal
        default: return .gray
        }
    }

    // MARK: - A. Junk File Scanner

    private var junkScannerView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if cleaner.isScanningJunk {
                    ProgressView().controlSize(.small)
                    Text(cleaner.junkScanStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { cleaner.cancelJunkScan() }
                        .buttonStyle(.bordered)
                } else {
                    Button {
                        cleaner.startJunkScan()
                    } label: {
                        Label(cleaner.junkItems.isEmpty ? "Scan Junk Files" : "Rescan", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)

                    if !cleaner.junkItems.isEmpty {
                        Text("Recoverable: \(formatBytes(cleaner.totalRecoverableBytes))")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if !cleaner.selectedJunkItems.isEmpty {
                        Button(role: .destructive) {
                            cleaner.showCleanJunkConfirmation = true
                        } label: {
                            Label("Move to Trash (\(formatBytes(cleaner.selectedJunkBytes)))", systemImage: "trash")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                }
            }

            if !cleaner.junkItems.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        categoryChip(title: "All (\(cleaner.junkItems.count))", isSelected: cleaner.selectedJunkCategory == nil) {
                            cleaner.selectedJunkCategory = nil
                        }
                        ForEach(JunkCategory.allCases) { cat in
                            let count = cleaner.junkItems.filter { $0.category == cat }.count
                            if count > 0 {
                                let catBytes = cleaner.junkItems.filter { $0.category == cat }.reduce(0) { $0 + $1.size }
                                categoryChip(
                                    title: "\(cat.rawValue) (\(formatBytes(catBytes)))",
                                    isSelected: cleaner.selectedJunkCategory == cat
                                ) {
                                    cleaner.selectedJunkCategory = cat
                                }
                            }
                        }
                    }
                }

                if let activeCat = cleaner.selectedJunkCategory {
                    HStack {
                        Button("Select All in \(activeCat.rawValue)") {
                            cleaner.setCategorySelection(activeCat, selected: true)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        Button("Deselect All") {
                            cleaner.setCategorySelection(activeCat, selected: false)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }

                List(cleaner.filteredJunkItems) { item in
                    HStack(spacing: 12) {
                        Toggle("", isOn: Binding(
                            get: { item.isSelected },
                            set: { _ in cleaner.toggleJunkSelection(id: item.id) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Image(systemName: item.category.iconName)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.body.weight(.medium))
                            Text("\(item.category.rawValue) • \(item.url.path)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text(formatBytes(item.size))
                            .font(.callout.monospacedDigit())
                        Button {
                            InstalledAppsManager.revealInFinder(item.url)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            } else if !cleaner.isScanningJunk {
                ContentUnavailableView(
                    "Scan for Safe Junk Files",
                    systemImage: "sparkles",
                    description: Text("Finds application caches, browser caches, logs, and temporary files without touching personal data or system files.")
                )
            }
        }
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - B. Large File Finder

    private var largeFileFinderView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if cleaner.isScanningLargeFiles {
                    ProgressView().controlSize(.small)
                    Text(cleaner.largeFilesScanStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { cleaner.cancelLargeFileScan() }
                        .buttonStyle(.bordered)
                } else {
                    Button {
                        cleaner.startLargeFileScan()
                    } label: {
                        Label(cleaner.largeFiles.isEmpty ? "Scan Large Files" : "Rescan", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)

                    Picker("Threshold", selection: $cleaner.largeFileThreshold) {
                        ForEach(LargeFileThreshold.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)

                    Spacer()

                    if !cleaner.selectedLargeFiles.isEmpty {
                        Button(role: .destructive) {
                            cleaner.showTrashLargeFilesConfirmation = true
                        } label: {
                            Label("Trash Selected (\(formatBytes(cleaner.selectedLargeFilesBytes)))", systemImage: "trash")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("Search large files by name, path, or type…", text: $cleaner.largeFileSearchQuery)
                    .textFieldStyle(.roundedBorder)
                Picker("Sort", selection: $cleaner.largeFileSortOrder) {
                    ForEach(LargeFileSortOrder.allCases) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .frame(width: 150)
            }

            if !cleaner.filteredLargeFiles.isEmpty {
                List(cleaner.filteredLargeFiles) { file in
                    HStack(spacing: 12) {
                        Toggle("", isOn: Binding(
                            get: { file.isSelected },
                            set: { _ in cleaner.toggleLargeFileSelection(id: file.id) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                            .resizable()
                            .frame(width: 28, height: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name).font(.body.weight(.medium))
                            Text("\(file.fileType) • Modified \(file.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(file.url.path)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        Text(formatBytes(file.size))
                            .font(.callout.bold().monospacedDigit())

                        Button("Preview") {
                            cleaner.previewLargeFile = file
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            InstalledAppsManager.revealInFinder(file.url)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            } else if !cleaner.isScanningLargeFiles {
                ContentUnavailableView(
                    cleaner.largeFiles.isEmpty ? "Find Large Files" : "No Matching Large Files",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(cleaner.largeFiles.isEmpty
                        ? "Scans your home directory for files larger than 100 MB, 500 MB, or 1 GB."
                        : "Try lowering the size threshold or clearing your search filter.")
                )
            }
        }
    }

    // MARK: - C. Application Manager

    private var applicationsManagerView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if cleaner.isScanningApps {
                    ProgressView().controlSize(.small)
                    Text(cleaner.appsScanStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { cleaner.cancelAppsScan() }
                        .buttonStyle(.bordered)
                } else {
                    Button {
                        cleaner.startAppsScan()
                    } label: {
                        Label(cleaner.installedApps.isEmpty ? "Scan Applications" : "Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }

                TextField("Search apps by name or bundle ID…", text: $cleaner.appSearchQuery)
                    .textFieldStyle(.roundedBorder)

                Picker("Sort", selection: $cleaner.appSortOrder) {
                    ForEach(AppSortOrder.allCases) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .frame(width: 140)
            }

            if !cleaner.filteredApps.isEmpty {
                List(cleaner.filteredApps) { app in
                    HStack(spacing: 12) {
                        Image(nsImage: app.icon)
                            .resizable()
                            .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.name).font(.body.weight(.semibold))
                                Text("v\(app.version)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if app.isRunning {
                                    Text("Running")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.green.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.green)
                                }
                                if app.isSelfApp {
                                    Text("This App")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.blue.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.blue)
                                }
                            }
                            Text(app.bundleId ?? app.url.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text(formatBytes(app.size))
                            .font(.callout.monospacedDigit())
                            .frame(width: 78, alignment: .trailing)

                        Button("Open") {
                            InstalledAppsManager.openApp(app)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            InstalledAppsManager.revealInFinder(app.url)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")

                        if app.isUserWritable && !app.isSelfApp && !app.isSystemApp {
                            Button("Rename") {
                                cleaner.renameDraft = app.name
                                cleaner.appToRename = app
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(app.isRunning)

                            Button(role: .destructive) {
                                cleaner.includeSupportFilesOnUninstall = true
                                cleaner.appToUninstall = app
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(app.isRunning)
                            .help("Move app to Trash")
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            } else if !cleaner.isScanningApps {
                ContentUnavailableView(
                    "Application Manager",
                    systemImage: "square.grid.2x2",
                    description: Text("Inspect installed macOS apps, sizes, versions, open or reveal in Finder, safely rename, or move to Trash.")
                )
            }
        }
        .onAppear {
            if cleaner.installedApps.isEmpty && !cleaner.isScanningApps {
                cleaner.startAppsScan()
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct LargeFilePreviewSheet: View {
    let file: LargeFileItem
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                    .resizable()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).font(.headline)
                    Text("\(file.fileType) • \(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let image = NSImage(contentsOf: file.url), file.size < 80_000_000 {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Location:").foregroundStyle(.secondary)
                    Text(file.url.path).font(.caption.monospaced()).textSelection(.enabled)
                }
                GridRow {
                    Text("Modified:").foregroundStyle(.secondary)
                    Text(file.modifiedAt.formatted(date: .long, time: .shortened)).font(.caption)
                }
            }

            HStack {
                Button("Open Default App") {
                    NSWorkspace.shared.open(file.url)
                }
                .buttonStyle(.bordered)
                Button("Reveal in Finder") {
                    InstalledAppsManager.revealInFinder(file.url)
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("Done", action: onClose)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

private struct RenameAppSheet: View {
    let app: InstalledAppItem
    @Binding var nameBinding: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Application").font(.headline)
            Text("Safely renames the `.app` display bundle on disk without modifying its bundle identifier or code signature.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Application Name", text: $nameBinding)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Rename", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .disabled(nameBinding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

private struct UninstallAppSheet: View {
    let app: InstalledAppItem
    @Binding var includeSupportBinding: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading) {
                    Text("Move \(app.name) to Trash?").font(.headline)
                    Text("App bundle size: \(ByteCountFormatter.string(fromByteCount: app.size, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !app.relatedSupportURLs.isEmpty {
                Toggle("Also move related user caches & preferences to Trash (\(app.relatedSupportURLs.count) items)", isOn: $includeSupportBinding)
                    .font(.subheadline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(app.relatedSupportURLs, id: \.path) { url in
                            Text(url.path)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
                .padding(8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Move to Trash", role: .destructive, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
