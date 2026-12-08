import SwiftUI
import AppKit

public struct ProjectHubView: View {
    @ObservedObject var hub: ProjectHubCoordinator
    @ObservedObject var db: DatabaseCoordinator
    @ObservedObject var github: GitHubCoordinator
    let onOpenDatabaseTab: () -> Void

    public init(
        hub: ProjectHubCoordinator,
        db: DatabaseCoordinator,
        github: GitHubCoordinator,
        onOpenDatabaseTab: @escaping () -> Void
    ) {
        self.hub = hub
        self.db = db
        self.github = github
        self.onOpenDatabaseTab = onOpenDatabaseTab
    }

    public var body: some View {
        HStack(spacing: 0) {
            if hub.showProjectListPane {
                compactProjectListDrawer
                    .frame(width: hub.projectListWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))

                OneMacVerticalSplitHandle(
                    width: $hub.projectListWidth,
                    minWidth: 185,
                    maxWidth: 380,
                    onDoubleTap: {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            hub.showProjectListPane = false
                        }
                    }
                )
            }

            if let project = hub.selectedProject {
                if hub.showProjectFeatureSidebar {
                    projectActionFeatureSidebar(project)
                        .frame(width: hub.projectFeatureSidebarWidth)
                        .transition(.move(edge: .leading).combined(with: .opacity))

                    OneMacVerticalSplitHandle(
                        width: $hub.projectFeatureSidebarWidth,
                        minWidth: 170,
                        maxWidth: 300,
                        onDoubleTap: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                hub.showProjectFeatureSidebar = false
                            }
                        }
                    )
                }

                ProjectWorkspaceTabsView(
                    hub: hub,
                    db: db,
                    github: github,
                    project: project,
                    onOpenDatabaseTab: onOpenDatabaseTab
                )
                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyWorkspaceSection
                    .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: hub.selectedProjectId)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: hub.showProjectListPane)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: hub.showProjectFeatureSidebar)
        .onAppear {
            hub.refreshAll()
            db.refreshAll()
            autoSelectInitialProjectIfNeeded()
        }
        .onChange(of: hub.projects) { _, _ in
            autoSelectInitialProjectIfNeeded()
        }
        .sheet(isPresented: $hub.showCreateSheet) {
            CreateProjectSheet(hub: hub, db: db)
        }
        .sheet(isPresented: $hub.showCloneSheet) {
            cloneSheetView
        }
        .sheet(isPresented: $hub.showSaveTemplateSheet) {
            saveTemplateSheetView
        }
        .alert(
            "\(hub.pendingConflictRole?.displayName ?? "Server") Port \(hub.pendingPortConflict?.port ?? 0) Conflict",
            isPresented: Binding(
                get: { hub.pendingPortConflict != nil },
                set: { shown in
                    if !shown {
                        hub.pendingPortConflict = nil
                        hub.pendingConflictProject = nil
                        hub.pendingConflictRole = nil
                    }
                }
            ),
            presenting: hub.pendingPortConflict
        ) { conflict in
            Button("Use Next Free Port") {
                hub.resolvePortConflictUseFreePort()
            }
            if !conflict.isProtected {
                Button("Stop Existing Process & Start", role: .destructive) {
                    hub.resolvePortConflictByTerminating()
                }
            }
            Button("Cancel", role: .cancel) {
                hub.pendingPortConflict = nil
                hub.pendingConflictProject = nil
                hub.pendingConflictRole = nil
            }
        } message: { conflict in
            Text("Port \(conflict.port) is currently used by \(conflict.applicationName) (\(conflict.processName), PID \(conflict.pid)).")
        }
        .alert(
            "Overwrite Existing .env File?",
            isPresented: $hub.pendingEnvOverwriteConfirmation
        ) {
            Button("Overwrite .env", role: .destructive) {
                if let p = hub.selectedProject {
                    hub.saveEnvChanges(for: p, confirmedOverwrite: true)
                }
            }
            Button("Cancel", role: .cancel) {
                hub.pendingEnvOverwriteConfirmation = false
            }
        } message: {
            Text("An existing .env file was found. Confirm before overwriting it.")
        }
        .alert(
            "Restore Project Backup?",
            isPresented: Binding(
                get: { hub.pendingRestoreBackup != nil },
                set: { if !$0 { hub.pendingRestoreBackup = nil } }
            ),
            presenting: hub.pendingRestoreBackup
        ) { archive in
            Button("Restore Archive", role: .destructive) {
                hub.confirmRestoreBackup(archive)
            }
            Button("Cancel", role: .cancel) {
                hub.pendingRestoreBackup = nil
            }
        } message: { archive in
            Text("Restore \(archive.projectName) from \(archive.archiveURL.lastPathComponent)?")
        }
        .alert(
            "Project Hub Notice",
            isPresented: Binding(
                get: { hub.errorMessage != nil },
                set: { if !$0 { hub.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                hub.errorMessage = nil
            }
        } message: {
            Text(hub.errorMessage ?? "")
        }
    }

    private func autoSelectInitialProjectIfNeeded() {
        guard hub.selectedProjectId == nil else { return }
        if let first = hub.runningProjects.first ?? hub.filteredProjects.first ?? hub.projects.first {
            hub.selectProject(first)
        }
    }

    // MARK: - Always-Visible Searchbox & Listed Projects Drawer

    private var compactProjectListDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("PROJECTS")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)

                if hub.isRefreshing {
                    ProgressView().controlSize(.mini)
                }

                Spacer()

                if !hub.runningProjects.isEmpty {
                    Button {
                        hub.stopAllManagedServers()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .foregroundStyle(OneMacVSCodeTheme.syntaxError)
                    }
                    .buttonStyle(.borderless)
                    .help("Stop All Running Servers")
                }

                Button {
                    hub.errorMessage = nil
                    hub.createProgressLog = ""
                    hub.createNeedsDbOverwritePrompt = false
                    hub.showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("New Project in ~/Projects")

                Button {
                    hub.showCloneSheet = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.borderless)
                .help("Clone GitHub Repo")

                Button {
                    hub.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh Projects")

                // Top-right corner arrow icon to hide list
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                        hub.showProjectListPane = false
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        .padding(4)
                        .background(OneMacVSCodeTheme.tabSelectedBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Hide Project List")
            }

            HStack(spacing: 6) {
                TextField("Search ~/Projects…", text: $hub.searchQuery)
                    .textFieldStyle(.roundedBorder)

                Toggle("Run", isOn: $hub.runningOnlyFilter)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .help("Show only running projects")
            }

            if hub.filteredProjects.isEmpty {
                VStack(spacing: 8) {
                    Text(hub.projects.isEmpty ? "No projects in ~/Projects" : "No matching projects")
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    Button("New Project") {
                        hub.errorMessage = nil
                        hub.createProgressLog = ""
                        hub.createNeedsDbOverwritePrompt = false
                        hub.showCreateSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(hub.filteredProjects, selection: Binding(
                    get: { hub.selectedProjectId },
                    set: { id in
                        if let id, let match = hub.projects.first(where: { $0.id == id }) {
                            hub.selectProject(match)
                        }
                    }
                )) { proj in
                    let isSelected = hub.selectedProjectId == proj.id
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor(for: proj.runState))
                            .frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(proj.name)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.white : OneMacVSCodeTheme.foreground)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                Text(proj.isUnifiedFullStack
                                     ? "BE + \(proj.frontend?.framework.displayName ?? "FE")"
                                     : proj.framework.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                                    .lineLimit(1)
                                if let br = proj.gitBranch {
                                    Text(br)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(OneMacVSCodeTheme.syntaxVariable.opacity(0.85))
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer()
                        if let port = proj.detectedPort {
                            Text(":\(port)")
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(proj.runState == .running ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.mutedForeground)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(proj.id)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        hub.selectProject(proj)
                    }
                    .contextMenu {
                        if proj.hasRunnableServer {
                            if proj.runState == .running || proj.runState == .starting {
                                Button("Restart Project") { hub.restartProject(proj) }
                                Button("Stop Project", role: .destructive) { hub.stopProject(proj) }
                            } else {
                                Button("Run Project") { hub.startProject(proj, openInBrowserWhenReady: false) }
                            }
                            Button("Open in Browser") { hub.openLiveSite(for: proj) }
                            Divider()
                        }
                        Button("Open with VS Code") { hub.openInVSCode(proj) }
                        Button("Open with Claude") { hub.openInClaude(proj) }
                        Button("Open with Gemini") { hub.connectWithGemini(proj) }
                        Button("Open with Antigravity") { hub.openWithAntigravity(proj) }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(8)
        .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.05)
    }

    // MARK: - Options Sidebar (With Top-Right Corner Arrow Icon + Clean Actions & App Launchers)

    private func projectActionFeatureSidebar(_ project: ManagedProject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(for: project.runState))
                    .frame(width: 7, height: 7)
                Text(project.name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                    .lineLimit(1)
                Spacer()
                // Top-right corner arrow icon to hide Options
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                        hub.showProjectFeatureSidebar = false
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        .padding(4)
                        .background(OneMacVSCodeTheme.tabSelectedBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Hide Options")
            }
            .padding(.horizontal, 2)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        featureNavItem("Overview & Logs", isSelected: hub.selectedDetailTab == 0) {
                            hub.selectedDetailTab = 0
                        }
                        featureNavItem("Project Map", isSelected: hub.selectedDetailTab == 1 && hub.filesAndMapMode == .map) {
                            hub.filesAndMapMode = .map
                            hub.selectedDetailTab = 1
                        }
                        featureNavItem("Files & Editor", isSelected: hub.selectedDetailTab == 1 && hub.filesAndMapMode != .map) {
                            hub.filesAndMapMode = .editor
                            hub.selectedDetailTab = 1
                        }
                        featureNavItem("Terminal", isSelected: hub.selectedDetailTab == 2) {
                            hub.ensureDefaultTerminals(for: project)
                            hub.selectedDetailTab = 2
                        }
                        featureNavItem("Git & GitHub", isSelected: hub.selectedDetailTab == 3) {
                            hub.selectedDetailTab = 3
                        }
                        featureNavItem("Env (.env)", isSelected: hub.selectedDetailTab == 4) {
                            hub.selectedDetailTab = 4
                        }
                        featureNavItem("Database", isSelected: hub.selectedDetailTab == 5) {
                            hub.selectedDetailTab = 5
                        }
                        featureNavItem("Health & Backups", isSelected: hub.selectedDetailTab == 6) {
                            hub.selectedDetailTab = 6
                        }
                    }

                    Divider().overlay(OneMacVSCodeTheme.border)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            if project.runState == .running || project.runState == .starting {
                                sidebarActionButton("Restart") {
                                    hub.restartProject(project)
                                }
                                sidebarActionButton("Stop", role: .destructive) {
                                    hub.stopProject(project)
                                }
                            } else {
                                sidebarActionButton("Run Project", disabled: !project.hasRunnableServer) {
                                    hub.startProject(project, openInBrowserWhenReady: false)
                                }
                            }
                        }

                        if project.backend != nil || project.frontend != nil {
                            HStack(spacing: 5) {
                                if let be = project.backend {
                                    sidebarActionButton(
                                        be.runState == .running ? "BE :\(be.detectedPort ?? be.preferredPort)" : "Run BE"
                                    ) {
                                        if be.runState == .running {
                                            hub.restartComponent(be, in: project)
                                        } else {
                                            hub.startComponent(be, in: project)
                                        }
                                    }
                                }

                                if let fe = project.frontend {
                                    sidebarActionButton(
                                        fe.runState == .running ? "FE :\(fe.detectedPort ?? fe.preferredPort)" : "Run FE"
                                    ) {
                                        if fe.runState == .running {
                                            hub.restartComponent(fe, in: project)
                                        } else {
                                            hub.startComponent(fe, in: project)
                                        }
                                    }
                                }
                            }
                        }

                        sidebarActionButton("Open Browser", disabled: !project.hasRunnableServer) {
                            hub.openLiveSite(for: project)
                        }
                    }

                    Divider().overlay(OneMacVSCodeTheme.border)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            sidebarActionButton("VS Code") { hub.openInVSCode(project) }
                            sidebarActionButton("Claude") { hub.openInClaude(project) }
                        }
                        HStack(spacing: 5) {
                            sidebarActionButton("Gemini") { hub.connectWithGemini(project) }
                            sidebarActionButton("Antigravity") { hub.openWithAntigravity(project) }
                        }
                        sidebarActionButton("Save Template") {
                            hub.saveTemplateName = "\(project.name) Template"
                            hub.showSaveTemplateSheet = true
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity)
        .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.05)
    }

    private var emptyWorkspaceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Project Workspace")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                Spacer()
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
                    }
                    .buttonStyle(.plain)
                    .help(hub.showProjectFeatureSidebar ? "Hide Options" : "Show Options")
                }
            }

            Spacer()

            VStack(spacing: 12) {
                Text(hub.projects.isEmpty ? "Create or clone a project into ~/Projects" : "Select a project from the list")
                    .font(.headline)
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                HStack(spacing: 10) {
                    Button("New Project") {
                        hub.errorMessage = nil
                        hub.createProgressLog = ""
                        hub.createNeedsDbOverwritePrompt = false
                        hub.showCreateSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Clone Repository") {
                        hub.showCloneSheet = true
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity)

            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.05)
    }

    private func featureNavItem(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                action()
            }
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : OneMacVSCodeTheme.menuForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    (isSelected ? OneMacVSCodeTheme.accent.opacity(0.85) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func sidebarActionButton(
        _ title: String,
        role: ButtonRole? = nil,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(role == .destructive ? OneMacVSCodeTheme.syntaxError : OneMacVSCodeTheme.foreground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(OneMacVSCodeTheme.tabSelectedBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.6)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
    }

    // MARK: - Helper Sheets

    private var cloneSheetView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Clone GitHub Repository into ~/Projects")
                    .font(.title3.bold())
                Spacer()
                Button("Cancel") { hub.showCloneSheet = false }.buttonStyle(.bordered)
            }

            if !github.repositories.isEmpty {
                Text("Quick Pick from Your Signed-In GitHub Account")
                    .font(.caption.bold())
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                List(github.repositories.prefix(12)) { repo in
                    HStack {
                        Text(repo.fullName).font(.subheadline)
                        Spacer()
                        Button("Select") {
                            hub.cloneRepoURL = repo.cloneUrl
                            hub.cloneFolderName = repo.name
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .frame(height: 150)
                .listStyle(.inset)
            }

            TextField("HTTPS Repository URL (https://github.com/...)", text: $hub.cloneRepoURL)
                .textFieldStyle(.roundedBorder)
            TextField("Folder Name in ~/Projects (optional)", text: $hub.cloneFolderName)
                .textFieldStyle(.roundedBorder)

            HStack {
                if hub.isCloning {
                    ProgressView().controlSize(.small)
                    Text("Cloning…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clone to ~/Projects") {
                    hub.cloneGitHubRepoIntoProjects()
                }
                .buttonStyle(.borderedProminent)
                .disabled(hub.cloneRepoURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hub.isCloning)
            }
        }
        .padding(20)
        .frame(width: 560, height: github.repositories.isEmpty ? 240 : 410)
    }

    private var saveTemplateSheetView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Project as Reusable Template")
                .font(.headline)
            TextField("Template Name", text: $hub.saveTemplateName)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { hub.showSaveTemplateSheet = false }.buttonStyle(.bordered)
                Button("Save Template") {
                    if let p = hub.selectedProject {
                        hub.saveCurrentProjectAsTemplate(p)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(hub.saveTemplateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func statusColor(for state: ProjectRunState) -> Color {
        switch state {
        case .running: return OneMacVSCodeTheme.runningGreen
        case .starting: return .orange
        case .error: return OneMacVSCodeTheme.syntaxError
        case .stopped: return OneMacVSCodeTheme.placeholderForeground
        }
    }
}
