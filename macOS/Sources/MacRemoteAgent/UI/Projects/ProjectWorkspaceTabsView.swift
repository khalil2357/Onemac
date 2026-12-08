import SwiftUI
import AppKit

public struct ProjectWorkspaceTabsView: View {
    @ObservedObject var hub: ProjectHubCoordinator
    @ObservedObject var db: DatabaseCoordinator
    @ObservedObject var github: GitHubCoordinator
    let project: ManagedProject
    let onOpenDatabaseTab: () -> Void

    public init(
        hub: ProjectHubCoordinator,
        db: DatabaseCoordinator,
        github: GitHubCoordinator,
        project: ManagedProject,
        onOpenDatabaseTab: @escaping () -> Void
    ) {
        self.hub = hub
        self.db = db
        self.github = github
        self.project = project
        self.onOpenDatabaseTab = onOpenDatabaseTab
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTopBar

            Group {
                switch hub.selectedDetailTab {
                case 0:
                    overviewAndLogsTab
                case 1:
                    filesEditorAndMapTab
                case 2:
                    integratedTerminalTab
                case 3:
                    gitAndGitHubTab
                case 4:
                    envTab
                case 5:
                    databaseTab
                default:
                    healthAndBackupTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.05)
    }

    // MARK: - Section Top Bar (Project Context + Top-Right List/Options Arrow Controls)

    private var sectionTopBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(runColor(project.runState))
                .frame(width: 8, height: 8)

            Text(activeTabTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(OneMacVSCodeTheme.foreground)

            Text("•")
                .font(.caption2)
                .foregroundStyle(OneMacVSCodeTheme.lineNumberForeground)

            Text(project.name)
                .font(.caption.monospaced())
                .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                .lineLimit(1)

            if let branch = hub.projectGitStatus?.currentBranch ?? project.gitBranch {
                Text(branch)
                    .font(.caption2.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.syntaxVariable)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(OneMacVSCodeTheme.tabSelectedBackground, in: Capsule())
            }

            Spacer()

            // Section top-right corner arrow controls for List and Options panes
            HStack(spacing: 5) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                        hub.showProjectListPane.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: hub.showProjectListPane ? "chevron.left" : "chevron.right")
                            .font(.caption2.weight(.bold))
                        Text("List")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(OneMacVSCodeTheme.menuForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(OneMacVSCodeTheme.tabSelectedBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(OneMacVSCodeTheme.borderStrong, lineWidth: 0.6)
                    )
                }
                .buttonStyle(.plain)
                .help(hub.showProjectListPane ? "Hide Project List" : "Open Project List")

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                        hub.showProjectFeatureSidebar.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: hub.showProjectFeatureSidebar ? "chevron.left" : "chevron.right")
                            .font(.caption2.weight(.bold))
                        Text("Options")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(OneMacVSCodeTheme.menuForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(OneMacVSCodeTheme.tabSelectedBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(OneMacVSCodeTheme.borderStrong, lineWidth: 0.6)
                    )
                }
                .buttonStyle(.plain)
                .help(hub.showProjectFeatureSidebar ? "Hide Options" : "Show Options")
            }
        }
        .padding(.bottom, 2)
    }

    private var activeTabTitle: String {
        switch hub.selectedDetailTab {
        case 0: return "Overview & Logs"
        case 1: return hub.filesAndMapMode == .map ? "Project Map & VS Code" : "Files, Editor & Map"
        case 2: return "Terminal"
        case 3: return "Git & GitHub"
        case 4: return "Environment (.env)"
        case 5: return "Database"
        default: return "Health & Backups"
        }
    }

    // MARK: - 0. Overview & Logs

    private var overviewAndLogsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !project.components.isEmpty {
                HStack(spacing: 10) {
                    if let backend = project.backend {
                        serviceComponentCard(backend)
                    }
                    if let frontend = project.frontend {
                        serviceComponentCard(frontend)
                    }
                }
            } else {
                HStack {
                    Text("No web dev server manifest found. Inspect structure via Project Map or open in VS Code.")
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                    Spacer()
                    Button("Project Map") {
                        hub.filesAndMapMode = .map
                        hub.selectedDetailTab = 1
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    Button("VS Code") {
                        hub.openInVSCode(project)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(10)
                .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                )
            }

            HStack(spacing: 8) {
                Text("Server Output Console")
                    .font(.caption.bold())
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                Spacer()
                Button("Project Map") {
                    hub.filesAndMapMode = .map
                    hub.selectedDetailTab = 1
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if let url = project.liveURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Text("Open \(url.absoluteString)")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Button("Clear") {
                    hub.projectServerLogs[project.id] = ""
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            ScrollView {
                Text(hub.projectServerLogs[project.id] ?? "Server not started yet. Click Run Project or Open Default Browser to start Backend first, then Frontend.")
                    .font(.caption.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
            )
        }
    }

    private func serviceComponentCard(_ comp: ProjectServiceComponent) -> some View {
        let color = runColor(comp.runState)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(comp.role.displayName)
                    .font(.caption.bold())
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                Text(comp.framework.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.syntaxType)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(OneMacVSCodeTheme.tabSelectedBackground, in: Capsule())
                Text(comp.runState.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                Spacer()
                Button("VS") {
                    hub.openNodeInVSCode(comp.directoryURL, in: project)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Open \(comp.role.displayName) folder in VS Code")

                if comp.runState == .running || comp.runState == .starting {
                    Button {
                        hub.restartComponent(comp, in: project)
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button(role: .destructive) {
                        hub.stopComponent(comp, in: project)
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    Button {
                        hub.startComponent(comp, in: project)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }

            HStack(spacing: 10) {
                Text("Folder: \(comp.relativePath == "." ? "root" : comp.relativePath)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                    .lineLimit(1)
                Text("Cmd: \(comp.devCommand)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                if let url = comp.liveURL, comp.runState == .running {
                    Button(url.absoluteString) {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.link)
                    .font(.caption2.monospaced())
                } else {
                    Text("Port :\(comp.preferredPort)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                }
                if let pid = comp.pid {
                    Text("PID \(pid)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                }
                if !comp.hasDependencies {
                    Text("Deps missing")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }

            if let err = comp.lastError, !err.isEmpty {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(OneMacVSCodeTheme.syntaxError)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
    }

    // MARK: - 1. VS Code Explorer, Code Editor & Interactive Project Map

    private var filesEditorAndMapTab: some View {
        HStack(spacing: 0) {
            if hub.filesAndMapMode != .map {
                vsCodeFileExplorerPane
                    .frame(width: hub.fileExplorerWidth)

                OneMacVerticalSplitHandle(width: $hub.fileExplorerWidth, minWidth: 165, maxWidth: 380)
            }

            VStack(alignment: .leading, spacing: 6) {
                filesMapAndVSCodeToolbar

                switch hub.filesAndMapMode {
                case .editor:
                    vsCodeEditorWorkspacePane
                case .map:
                    ProjectMapInteractiveView(
                        hub: hub,
                        project: project,
                        onOpenDatabaseTab: onOpenDatabaseTab
                    )
                case .split:
                    VStack(spacing: 6) {
                        ProjectMapInteractiveView(
                            hub: hub,
                            project: project,
                            onOpenDatabaseTab: onOpenDatabaseTab
                        )
                        .frame(minHeight: 175, maxHeight: 250)

                        vsCodeEditorWorkspacePane
                    }
                }
            }
            .padding(.leading, hub.filesAndMapMode == .map ? 0 : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $hub.showCreateFileSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Create File in \(hub.currentExplorerDirectory?.lastPathComponent ?? project.name)")
                    .font(.headline)
                TextField("Filename (e.g. notes.md or config.json)", text: $hub.newFileNameInput)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { hub.showCreateFileSheet = false }.buttonStyle(.bordered)
                    Button("Create File") {
                        hub.createNewFileInExplorer(for: project)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(hub.newFileNameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 380)
        }
    }

    private var vsCodeFileExplorerPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Button {
                    hub.explorerSearchQuery = ""
                    hub.navigateParentDirectoryInExplorer(for: project)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(hub.currentExplorerDirectory == nil || ProjectManagerService.resolveCanonicalURL(hub.currentExplorerDirectory ?? project.rootURL) == ProjectManagerService.resolveCanonicalURL(project.rootURL))

                Text((hub.currentExplorerDirectory?.lastPathComponent ?? project.name).uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                    .lineLimit(1)

                Spacer()

                Toggle("All", isOn: Binding(
                    get: { hub.showHiddenExplorerFiles },
                    set: { val in
                        hub.showHiddenExplorerFiles = val
                        hub.refreshExplorerListing(for: project)
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption2)

                Button {
                    hub.showCreateFileSheet = true
                } label: {
                    Image(systemName: "doc.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("New File")

                Button("VS") {
                    hub.openNodeInVSCode(hub.currentExplorerDirectory ?? project.rootURL, in: project)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Open Folder in VS Code")
            }

            TextField("Search project files…", text: Binding(
                get: { hub.explorerSearchQuery },
                set: { val in
                    hub.explorerSearchQuery = val
                    hub.refreshExplorerListing(for: project)
                }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.caption)

            List(hub.explorerNodes) { node in
                let isSelected = hub.selectedEditorFileURL.map { ProjectManagerService.resolveCanonicalURL($0) == ProjectManagerService.resolveCanonicalURL(node.url) } ?? false
                HStack(spacing: 6) {
                    Circle()
                        .fill(explorerBadgeColor(for: node))
                        .frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(node.name)
                            .font(.caption)
                            .foregroundStyle(isSelected ? Color.white : OneMacVSCodeTheme.foreground)
                            .lineLimit(1)
                        if !hub.explorerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(node.relativePath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if node.isDirectory {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(OneMacVSCodeTheme.lineNumberForeground)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    (isSelected ? OneMacVSCodeTheme.accent.opacity(0.35) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    hub.openFileInEditor(node, for: project)
                }
                .contextMenu {
                    if !node.isDirectory {
                        Button("Open in OneMac Editor") {
                            hub.openFileInEditor(node, for: project)
                        }
                    } else {
                        Button("Browse Folder") {
                            hub.openFileInEditor(node, for: project)
                        }
                    }
                    Button("Open in VS Code") {
                        hub.openNodeInVSCode(node.url, in: project)
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([node.url])
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
            )
        }
        .padding(.trailing, 4)
    }

    private var filesMapAndVSCodeToolbar: some View {
        HStack(spacing: 8) {
            Picker("Mode", selection: $hub.filesAndMapMode) {
                ForEach(ProjectFilesMapMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 270)

            Spacer()

            if let fileURL = hub.selectedEditorFileURL {
                Text("Ln \(hub.editorCursorLine), Col \(hub.editorCursorColumn)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)

                Button("Reload") {
                    hub.openFileURLInEditor(fileURL, for: project)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Save File") {
                    hub.saveEditedFile(for: project)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut("s", modifiers: .command)
            }

            Button("Open in VS Code") {
                hub.openCurrentFileInVSCode(for: project)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open active file at current line & column in Visual Studio Code")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(OneMacVSCodeTheme.headerBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
    }

    private var vsCodeEditorWorkspacePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !hub.openEditorTabs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(hub.openEditorTabs, id: \.self) { tabURL in
                            let isActive = hub.selectedEditorFileURL.map { ProjectManagerService.resolveCanonicalURL($0) == ProjectManagerService.resolveCanonicalURL(tabURL) } ?? false
                            HStack(spacing: 6) {
                                Button {
                                    hub.openFileURLInEditor(tabURL, for: project)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(tabURL.lastPathComponent)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(isActive ? Color.white : OneMacVSCodeTheme.placeholderForeground)
                                        if isActive && hub.isEditorDirty {
                                            Circle()
                                                .fill(OneMacVSCodeTheme.syntaxString)
                                                .frame(width: 6, height: 6)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    hub.closeEditorTab(tabURL, for: project)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(OneMacVSCodeTheme.lineNumberForeground)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isActive ? OneMacVSCodeTheme.editorBackground : OneMacVSCodeTheme.tabBarBackground)
                            .overlay(alignment: .top) {
                                if isActive {
                                    Rectangle()
                                        .fill(OneMacVSCodeTheme.accent)
                                        .frame(height: 2)
                                }
                            }
                        }
                    }
                }
                .background(OneMacVSCodeTheme.sideBarBackground)
            }

            if let fileURL = hub.selectedEditorFileURL {
                HStack(spacing: 6) {
                    Text(relativePathDisplay(for: fileURL))
                        .font(.caption2.monospaced())
                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        .lineLimit(1)
                    if hub.isEditorDirty {
                        Text("Modified")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(OneMacVSCodeTheme.syntaxString)
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(OneMacVSCodeTheme.editorBackground)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(OneMacVSCodeTheme.border).frame(height: 0.75)
                }

                VSCodeCodeEditorRepresentable(
                    text: Binding(
                        get: { hub.editorContent },
                        set: { newText in
                            hub.editorContent = newText
                            if hub.selectedEditorFileURL != nil {
                                hub.isEditorDirty = true
                            }
                        }
                    ),
                    fileURL: fileURL,
                    cursorLine: $hub.editorCursorLine,
                    cursorColumn: $hub.editorCursorColumn
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    Text("Select a file from Explorer or click any node in the Project Map.")
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    Button("Open Folder in VS Code") {
                        hub.openInVSCode(project)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OneMacVSCodeTheme.editorBackground)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
    }

    private func relativePathDisplay(for fileURL: URL) -> String {
        let rootPath = project.rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let filePath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
        if filePath.hasPrefix(rootPath + "/") {
            return String(filePath.dropFirst(rootPath.count + 1)).replacingOccurrences(of: "/", with: " › ")
        }
        return fileURL.lastPathComponent
    }

    private func explorerBadgeColor(for node: ProjectFileNode) -> Color {
        if node.isDirectory { return OneMacVSCodeTheme.syntaxKeyword }
        switch node.url.pathExtension.lowercased() {
        case "ts", "tsx": return OneMacVSCodeTheme.syntaxConstant
        case "js", "jsx": return OneMacVSCodeTheme.syntaxFunction
        case "swift": return OneMacVSCodeTheme.syntaxString
        case "php": return OneMacVSCodeTheme.syntaxControl
        case "json": return OneMacVSCodeTheme.syntaxNumber
        case "md": return OneMacVSCodeTheme.accent
        default:
            return node.name.hasPrefix(".env") ? OneMacVSCodeTheme.syntaxComment : OneMacVSCodeTheme.syntaxVariable
        }
    }

    // MARK: - 2. Dynamic Multi-Terminal (Backend, Frontend, Database, Workspace in One Window)

    private var integratedTerminalTab: some View {
        let tabs = hub.terminalTabsByProject[project.id] ?? []
        let activeTabId = hub.activeTerminalTabByProject[project.id] ?? tabs.first?.id
        let activeTab = tabs.first(where: { $0.id == activeTabId }) ?? tabs.first

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tabs) { tab in
                            let isSelected = tab.id == activeTab?.id
                            HStack(spacing: 5) {
                                Button {
                                    hub.activeTerminalTabByProject[project.id] = tab.id
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(terminalBadgeColor(tab.target))
                                            .frame(width: 6, height: 6)
                                        Text(tab.title)
                                            .font(.caption.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? Color.white : OneMacVSCodeTheme.menuForeground)
                                    }
                                }
                                .buttonStyle(.plain)

                                if tabs.count > 1 {
                                    Button {
                                        hub.closeTerminal(tab, for: project)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(OneMacVSCodeTheme.lineNumberForeground)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                (isSelected ? OneMacVSCodeTheme.accent.opacity(0.45) : OneMacVSCodeTheme.tabBarBackground),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        }
                    }
                }

                Menu {
                    if project.backend != nil {
                        Button("+ Backend Terminal") {
                            hub.addTerminal(for: project, target: .backend)
                        }
                    }
                    if project.frontend != nil {
                        Button("+ Frontend Terminal") {
                            hub.addTerminal(for: project, target: .frontend)
                        }
                    }
                    Button("+ Database Terminal") {
                        hub.addTerminal(for: project, target: .database)
                    }
                    Button("+ Workspace Terminal") {
                        hub.addTerminal(for: project, target: .workspace)
                    }
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()

                Picker("Layout", selection: $hub.terminalLayoutMode) {
                    ForEach(ProjectTerminalLayoutMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(OneMacVSCodeTheme.headerBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
            )

            if tabs.isEmpty {
                VStack(spacing: 8) {
                    ProgressView("Starting project terminals…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hub.terminalLayoutMode == .singleFocus || tabs.count == 1, let focused = activeTab {
                let sess = hub.terminalPool.session(
                    forKey: focused.sessionKey,
                    directory: focused.directory,
                    baseProjectsRoot: hub.projectsRoot,
                    extraEnvironment: focused.extraEnvironment
                )
                IntegratedTerminalView(
                    session: sess,
                    baseProjectsRoot: hub.projectsRoot,
                    headerTitle: focused.title,
                    badgeColor: terminalBadgeColor(focused.target),
                    onClose: tabs.count > 1 ? { hub.closeTerminal(focused, for: project) } : nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let columns = tabs.count <= 2
                    ? [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                    : [GridItem(.adaptive(minimum: 320), spacing: 8)]

                GeometryReader { geo in
                    let rowsCount = tabs.count <= 2 ? 1 : max(2, Int(ceil(Double(tabs.count) / 2.0)))
                    let cellHeight = max(210, (geo.size.height - CGFloat(rowsCount - 1) * 8) / CGFloat(rowsCount))
                    ScrollView(showsIndicators: true) {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(tabs) { tab in
                                let sess = hub.terminalPool.session(
                                    forKey: tab.sessionKey,
                                    directory: tab.directory,
                                    baseProjectsRoot: hub.projectsRoot,
                                    extraEnvironment: tab.extraEnvironment
                                )
                                IntegratedTerminalView(
                                    session: sess,
                                    baseProjectsRoot: hub.projectsRoot,
                                    headerTitle: tab.title,
                                    badgeColor: terminalBadgeColor(tab.target),
                                    onClose: tabs.count > 1 ? { hub.closeTerminal(tab, for: project) } : nil
                                )
                                .frame(height: cellHeight)
                                .padding(8)
                                .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(
                                            tab.id == activeTab?.id ? OneMacVSCodeTheme.accent.opacity(0.65) : OneMacVSCodeTheme.border,
                                            lineWidth: 0.75
                                        )
                                )
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            hub.ensureDefaultTerminals(for: project)
        }
        .onChange(of: project.id) { _, _ in
            hub.ensureDefaultTerminals(for: project)
        }
    }

    private func terminalBadgeColor(_ target: ProjectTerminalTarget) -> Color {
        switch target {
        case .backend: return OneMacVSCodeTheme.syntaxType
        case .frontend: return OneMacVSCodeTheme.syntaxConstant
        case .database: return OneMacVSCodeTheme.syntaxFunction
        case .workspace: return OneMacVSCodeTheme.runningGreen
        }
    }

    // MARK: - 3. Git & GitHub

    private var gitAndGitHubTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !project.isGitRepo {
                VStack(spacing: 10) {
                    ContentUnavailableView(
                        "Not a Git Repository",
                        systemImage: "arrow.triangle.branch",
                        description: Text("Initialize Git to manage branches, diffs, rollbacks, and GitHub Pull Requests.")
                    )
                    Button("Initialize Git Repository") {
                        _ = try? LocalGitService.runGit(arguments: ["init"], in: project.rootURL)
                        hub.refreshAll()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                gitHeaderBar
                gitReviewBanner
                gitBranchAndCommitBar
                gitChangesAndDiffSplit
            }
        }
        .alert(
            "Rollback Commit \(hub.pendingRollbackCommit?.shortSha ?? "")?",
            isPresented: Binding(
                get: { hub.pendingRollbackCommit != nil },
                set: { if !$0 { hub.pendingRollbackCommit = nil } }
            ),
            presenting: hub.pendingRollbackCommit
        ) { commit in
            Button("Revert Commit", role: .destructive) {
                hub.confirmRollbackCommit(commit, for: project)
            }
            Button("Cancel", role: .cancel) {
                hub.pendingRollbackCommit = nil
            }
        } message: { commit in
            Text("Safely revert '\(commit.message)' (\(commit.shortSha)) on the current branch without closing running servers.")
        }
        .sheet(isPresented: $hub.showCreatePRSheet) {
            createPRSheetView
        }
    }

    private var gitHeaderBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(hub.projectGitStatus?.currentBranch ?? project.gitBranch ?? "HEAD", systemImage: "arrow.triangle.branch")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(OneMacVSCodeTheme.accent.opacity(0.24), in: Capsule())

                if let st = hub.projectGitStatus {
                    Text("↑\(st.ahead) ↓\(st.behind) • \(st.changes.count) changed")
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                }

                if project.runState == .running {
                    Text("Servers Stay Running")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(OneMacVSCodeTheme.runningGreen)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(OneMacVSCodeTheme.runningGreen.opacity(0.16), in: Capsule())
                }

                Spacer()

                if !hub.projectGitBranches.isEmpty {
                    Menu("Switch Branch") {
                        ForEach(hub.projectGitBranches, id: \.self) { branch in
                            Button(branch) {
                                hub.gitCheckoutBranch(project, branch: branch, create: false)
                            }
                        }
                    }
                    .menuStyle(.borderedButton)
                }

                Button("Review") { hub.runLocalGitReview(for: project) }.buttonStyle(.bordered)
                Button("Pull") { hub.gitPushOrPull(project, isPush: false) }.buttonStyle(.bordered)
                Button("Push") { hub.gitPushOrPull(project, isPush: true) }.buttonStyle(.borderedProminent)

                Button("Create PR") {
                    let curBranch = hub.projectGitStatus?.currentBranch ?? project.gitBranch ?? ""
                    hub.prTitleInput = "Update from \(curBranch)"
                    hub.prBaseBranchInput = hub.projectGitBranches.contains("main") ? "main" : (hub.projectGitBranches.contains("master") ? "master" : "main")
                    hub.showCreatePRSheet = true
                }
                .buttonStyle(.bordered)
                .disabled(hub.detectedGitOrigin == nil)
            }

            if let prURL = hub.createdPRHTMLURL, let url = URL(string: prURL) {
                HStack {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(OneMacVSCodeTheme.runningGreen)
                    Button("Opened Pull Request: \(prURL)") {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
    }

    @ViewBuilder
    private var gitReviewBanner: some View {
        if let reviewSummary = hub.projectGitReviewSummary {
            VStack(alignment: .leading, spacing: 4) {
                Text(reviewSummary).font(.caption.bold())
                ForEach(hub.projectGitReviewFindings.prefix(4)) { f in
                    Text("[\(f.severity.uppercased())] \(f.file): \(f.detail)")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var gitBranchAndCommitBar: some View {
        HStack(spacing: 8) {
            TextField("New branch name…", text: $hub.projectNewBranch)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 190)
            Button("Create & Switch") {
                hub.gitCheckoutBranch(project, branch: hub.projectNewBranch, create: true)
            }
            .buttonStyle(.bordered)
            .disabled(hub.projectNewBranch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            TextField("Commit message…", text: $hub.projectCommitMsg)
                .textFieldStyle(.roundedBorder)
            Button("Commit") {
                hub.gitCommitProject(project)
            }
            .buttonStyle(.borderedProminent)
            .disabled(hub.projectCommitMsg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var gitChangesAndDiffSplit: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Working Changes (click to inspect diff)")
                    .font(.caption.bold())
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)

                List(hub.projectGitStatus?.changes ?? []) { ch in
                    HStack {
                        Text(ch.statusCode)
                            .font(.caption2.monospaced().bold())
                            .frame(width: 24)
                        Text(ch.path)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        hub.inspectGitFileDiff(ch.path, for: project)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(minHeight: 110)

                Text("Recent Commits (Rollback)")
                    .font(.caption.bold())
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)

                List(hub.projectGitCommits.prefix(12)) { c in
                    HStack(spacing: 6) {
                        Text(c.shortSha)
                            .font(.caption2.monospaced())
                            .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                        Text(c.message)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Button("Rollback") {
                            hub.pendingRollbackCommit = c
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .frame(minWidth: 250)

            VStack(alignment: .leading, spacing: 6) {
                Text(hub.selectedGitDiffPath.map { "Diff Review: \($0)" } ?? "Select a changed file to inspect diff")
                    .font(.caption.bold())
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)

                ScrollView {
                    Text(hub.selectedGitDiffText.isEmpty ? "No file selected." : hub.selectedGitDiffText)
                        .font(.caption.monospaced())
                        .foregroundStyle(OneMacVSCodeTheme.foreground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var createPRSheetView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create Pull Request (\(hub.detectedGitOrigin.map { "\($0.owner)/\($0.repo)" } ?? project.name))")
                .font(.headline)
            Text("Branch: \(hub.projectGitStatus?.currentBranch ?? project.gitBranch ?? "HEAD") → \(hub.prBaseBranchInput)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            TextField("Pull Request Title", text: $hub.prTitleInput)
                .textFieldStyle(.roundedBorder)
            TextField("Base Branch (e.g. main)", text: $hub.prBaseBranchInput)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $hub.prBodyInput)
                .font(.caption)
                .frame(height: 110)
                .padding(4)
                .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                if hub.isCreatingPR { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { hub.showCreatePRSheet = false }.buttonStyle(.bordered)
                Button("Create Pull Request") {
                    hub.createPullRequestForProject(project)
                }
                .buttonStyle(.borderedProminent)
                .disabled(hub.prTitleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hub.isCreatingPR)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    // MARK: - 4. Backend & Frontend Separated .env Management

    private var envTab: some View {
        let scopes = hub.availableEnvScopes(for: project)
        let activeFileURL = hub.activeEnvFileURL ?? hub.envTargetFileURL(for: project, scope: hub.selectedEnvScope)
        let fileExists = FileManager.default.fileExists(atPath: activeFileURL.path)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("Scope", selection: Binding(
                    get: { hub.selectedEnvScope },
                    set: { newScope in
                        hub.loadEnvEntries(for: project, scope: newScope)
                    }
                )) {
                    ForEach(scopes) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Text(activeFileURL.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    .lineLimit(1)

                Spacer()

                if fileExists {
                    Button("VS Code") {
                        hub.openNodeInVSCode(activeFileURL, in: project)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button("Import .env File") {
                    hub.importEnvFileFromPanel(for: project)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Import .env.example") {
                    hub.importExampleEnv(for: project)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if fileExists {
                    Button(role: .destructive) {
                        hub.pendingDeleteEnvFileURL = activeFileURL
                    } label: {
                        Text("Delete File")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                TextField("KEY", text: $hub.newEnvKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                TextField("Value", text: $hub.newEnvValue)
                    .textFieldStyle(.roundedBorder)
                Button("Add / Update Key") {
                    hub.addEnvVariable()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("Save \(hub.selectedEnvScope.displayName)") {
                    hub.saveEnvChanges(for: project, confirmedOverwrite: false)
                }
                .buttonStyle(.borderedProminent)
            }

            List {
                ForEach(hub.envEntries.indices, id: \.self) { idx in
                    let entry = hub.envEntries[idx]
                    if !entry.isCommentOrBlank {
                        HStack(spacing: 8) {
                            Text(entry.key)
                                .font(.caption.monospaced().bold())
                                .foregroundStyle(OneMacVSCodeTheme.syntaxVariable)
                                .frame(width: 210, alignment: .leading)
                            TextField(
                                "",
                                text: Binding(
                                    get: { hub.envEntries[idx].value },
                                    set: { hub.envEntries[idx].value = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            Button(role: .destructive) {
                                hub.envEntries.remove(at: idx)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
            )
        }
        .alert(
            "Delete .env File?",
            isPresented: Binding(
                get: { hub.pendingDeleteEnvFileURL != nil },
                set: { if !$0 { hub.pendingDeleteEnvFileURL = nil } }
            ),
            presenting: hub.pendingDeleteEnvFileURL
        ) { targetURL in
            Button("Delete \(targetURL.lastPathComponent)", role: .destructive) {
                hub.confirmDeleteEnvFile(targetURL, for: project)
            }
            Button("Cancel", role: .cancel) {
                hub.pendingDeleteEnvFileURL = nil
            }
        } message: { targetURL in
            Text("Permanently remove \(targetURL.path)?")
        }
    }

    // MARK: - 5. Database

    private var databaseTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let dbLink = project.databaseLink {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connected Database: \(dbLink.databaseName)")
                            .font(.headline)
                        Text("\(dbLink.engine.displayName) • \(dbLink.username)@\(dbLink.host):\(dbLink.port)")
                            .font(.caption.monospaced())
                            .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                    }
                    Spacer()
                    Button("Open Database Management") {
                        onOpenDatabaseTab()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(OneMacVSCodeTheme.accent.opacity(0.45), lineWidth: 0.75)
                )
            } else {
                Text("No configured database connection found in .env yet.")
                    .font(.caption)
                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
            }

            if !project.databaseRequirements.isEmpty {
                HStack(spacing: 8) {
                    Text("Detected Database Requirements:")
                        .font(.caption.bold())
                    ForEach(project.databaseRequirements, id: \.self) { req in
                        Text(req)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(OneMacVSCodeTheme.syntaxConstant)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(OneMacVSCodeTheme.tabSelectedBackground, in: Capsule())
                    }
                }
            }

            Button("Manage All Local Databases") {
                onOpenDatabaseTab()
            }
            .buttonStyle(.bordered)

            Spacer()
        }
    }

    // MARK: - 6. Health & Backups

    private var healthAndBackupTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Diagnostics & Health Check")
                    .font(.headline)
                Spacer()
                if hub.isRunningHealthCheck {
                    ProgressView().controlSize(.small)
                }
                Button("Run Health Check") {
                    hub.runHealthCheck(for: project)
                }
                .buttonStyle(.borderedProminent)
            }

            if let report = hub.healthReport {
                ForEach(report.issues) { issue in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: issue.severity == .ok ? "checkmark.circle.fill" : (issue.severity == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                            .foregroundStyle(issue.severity == .ok ? OneMacVSCodeTheme.runningGreen : (issue.severity == .warning ? .orange : OneMacVSCodeTheme.syntaxError))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.title).font(.subheadline.weight(.semibold))
                            Text(issue.detail).font(.caption).foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            Divider().overlay(OneMacVSCodeTheme.border)

            HStack {
                Text("Project Backups (.tar.gz)")
                    .font(.headline)
                Spacer()
                Button("Create Backup") {
                    hub.createBackupForProject(project)
                }
                .buttonStyle(.bordered)
            }

            List(hub.backups) { b in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.archiveURL.lastPathComponent)
                            .font(.caption.monospaced().weight(.medium))
                        Text(ByteCountFormatter.string(fromByteCount: b.sizeBytes, countStyle: .file))
                            .font(.caption2)
                            .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    }
                    Spacer()
                    Button("Restore") {
                        hub.pendingRestoreBackup = b
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
            )
        }
    }

    private func runColor(_ state: ProjectRunState) -> Color {
        switch state {
        case .running: return OneMacVSCodeTheme.runningGreen
        case .starting: return .orange
        case .error: return OneMacVSCodeTheme.syntaxError
        case .stopped: return OneMacVSCodeTheme.placeholderForeground
        }
    }
}
