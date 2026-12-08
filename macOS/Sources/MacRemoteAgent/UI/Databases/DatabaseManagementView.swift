import SwiftUI

public struct DatabaseManagementView: View {
    @ObservedObject var db: DatabaseCoordinator
    @ObservedObject var hub: ProjectHubCoordinator

    public init(db: DatabaseCoordinator, hub: ProjectHubCoordinator) {
        self.db = db
        self.hub = hub
    }

    public var body: some View {
        HStack(spacing: 0) {
            if db.showDatabaseListPane {
                databaseExplorerPane
                    .frame(width: db.databaseListWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))

                OneMacVerticalSplitHandle(
                    width: $db.databaseListWidth,
                    minWidth: 195,
                    maxWidth: 360,
                    onDoubleTap: {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            db.showDatabaseListPane = false
                        }
                    }
                )
            }

            mainWorkspacePane
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: db.showDatabaseListPane)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: db.showDatabaseTablesPane)
        .onAppear {
            hub.refreshAll()
            db.refreshAll()
        }
        .sheet(isPresented: $db.showCreateDbSheet) {
            createDatabaseSheet
        }
        .sheet(isPresented: Binding(
            get: { db.renameTargetDb != nil },
            set: { if !$0 { db.renameTargetDb = nil } }
        )) {
            renameDatabaseSheet
        }
        .sheet(isPresented: Binding(
            get: { db.editingProfile != nil },
            set: { if !$0 { db.editingProfile = nil } }
        )) {
            editConnectionSheet
        }
        .alert(
            "Delete Database?",
            isPresented: Binding(
                get: { db.pendingDeleteDb != nil },
                set: { if !$0 { db.pendingDeleteDb = nil } }
            ),
            presenting: db.pendingDeleteDb
        ) { target in
            if DatabaseServiceManager.isSystemDatabase(target.name) {
                Button("OK", role: .cancel) { db.pendingDeleteDb = nil }
            } else if !target.connectedProjects.isEmpty {
                Button("Force Delete Anyway", role: .destructive) {
                    db.confirmDeleteDatabase(target, forceIfConnected: true)
                }
                Button("Cancel", role: .cancel) { db.pendingDeleteDb = nil }
            } else {
                Button("Delete '\(target.name)'", role: .destructive) {
                    db.confirmDeleteDatabase(target, forceIfConnected: false)
                }
                Button("Cancel", role: .cancel) { db.pendingDeleteDb = nil }
            }
        } message: { target in
            if DatabaseServiceManager.isSystemDatabase(target.name) {
                Text("'\(target.name)' is a protected system database and cannot be deleted.")
            } else if !target.connectedProjects.isEmpty {
                Text("Warning: '\(target.name)' is actively configured in project(s): \(target.connectedProjects.joined(separator: ", ")). Deleting it may break those projects.")
            } else {
                Text("This permanently drops database '\(target.name)' from \(target.engine.displayName).")
            }
        }
        .alert(
            "Active Projects Use \(db.pendingStopService?.displayName ?? "Database")",
            isPresented: Binding(
                get: { db.pendingStopService != nil },
                set: { if !$0 { db.pendingStopService = nil } }
            ),
            presenting: db.pendingStopService
        ) { service in
            Button("Stop Service Anyway", role: .destructive) {
                db.performServiceAction(service, action: "stop")
            }
            Button("Cancel", role: .cancel) {
                db.pendingStopService = nil
            }
        } message: { service in
            let linked = db.databases
                .filter { $0.engine == service.engine && !$0.connectedProjects.isEmpty }
                .flatMap(\.connectedProjects)
            Text("Stopping \(service.displayName) may disrupt connected project(s): \(Array(Set(linked)).sorted().joined(separator: ", ")).")
        }
        .alert(
            "Database Error",
            isPresented: Binding(
                get: { db.errorMessage != nil },
                set: { if !$0 { db.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                db.errorMessage = nil
            }
        } message: {
            Text(db.errorMessage ?? "")
        }
    }

    // MARK: - Left Explorer Pane (Search, Engine Filter, Service Dots, Database List)

    private var databaseExplorerPane: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text("DATABASES")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)

                if db.isLoading {
                    ProgressView().controlSize(.mini)
                }

                Spacer()

                Menu {
                    Button("All Engines") { db.engineFilter = nil }
                    ForEach(DatabaseEngineType.allCases) { eng in
                        Button(eng.displayName) { db.engineFilter = eng }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 22)
                .help("Filter by Database Engine")

                Button {
                    db.newDbName = ""
                    if db.newDbProfileId.isEmpty {
                        db.newDbProfileId = db.profiles.first?.id ?? ""
                    }
                    db.showCreateDbSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Create New Database")

                Button {
                    db.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh Databases")

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                        db.showDatabaseListPane = false
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        .padding(4)
                        .background(OneMacVSCodeTheme.tabSelectedBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Hide Database List")
            }

            TextField("Search databases…", text: $db.searchDatabaseQuery)
                .textFieldStyle(.roundedBorder)

            // Compact inline engine status pills with controls & Keychain access
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(db.services) { svc in
                        Menu {
                            Text("\(svc.displayName) • \(svc.isRunning ? "Running :\(svc.port)" : "Stopped")")
                            Divider()
                            if svc.isRunning {
                                Button("Restart \(svc.displayName)") {
                                    db.requestServiceAction(svc, action: "restart")
                                }
                                Button("Stop \(svc.displayName)", role: .destructive) {
                                    db.requestServiceAction(svc, action: "stop")
                                }
                            } else {
                                Button("Start \(svc.displayName)") {
                                    db.requestServiceAction(svc, action: "start")
                                }
                                .disabled(!svc.isInstalled)
                            }
                            if let matchedProfile = db.profiles.first(where: { $0.engine == svc.engine }) {
                                Divider()
                                Button("Edit Keychain Credentials…") {
                                    db.beginEditProfile(matchedProfile)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(svc.isRunning ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.placeholderForeground)
                                    .frame(width: 6, height: 6)
                                Text(svc.displayName)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(OneMacVSCodeTheme.menuForeground)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(OneMacVSCodeTheme.tabSelectedBackground, in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }

            if db.filteredDatabases.isEmpty {
                VStack(spacing: 8) {
                    Text(db.databases.isEmpty ? "No running local databases" : "No matching databases")
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    Button("Refresh") {
                        db.refreshAll()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(db.filteredDatabases) { item in
                    let isSelected = db.selectedDatabase?.id == item.id
                    HStack(spacing: 7) {
                        Circle()
                            .fill(item.isConnected ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.syntaxError)
                            .frame(width: 7, height: 7)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.white : OneMacVSCodeTheme.foreground)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                Text(item.engine.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(OneMacVSCodeTheme.syntaxConstant)
                                Text("\(item.tableCount) tbl")
                                    .font(.caption2)
                                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                            }
                        }

                        Spacer()

                        Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 5)
                    .background(
                        (isSelected ? OneMacVSCodeTheme.accent.opacity(0.35) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        db.selectDatabase(item)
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

    // MARK: - Right Main Workspace (Project-Map Design + Clean Data Studio)

    private var mainWorkspacePane: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTopBar

            if let selected = db.selectedDatabase {
                if db.workspaceViewMode == 0 {
                    databaseMapOverview(selected)
                } else {
                    databaseStudioBrowser(selected)
                }
            } else {
                Spacer()
                VStack(spacing: 10) {
                    Text("Select a database from the left explorer")
                        .font(.headline)
                        .foregroundStyle(OneMacVSCodeTheme.foreground)
                    Text("Start MySQL, MariaDB, or PostgreSQL from the engine pills on the left, or create a new database.")
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.05)
    }

    private var sectionTopBar: some View {
        HStack(spacing: 8) {
            if let selected = db.selectedDatabase {
                Circle()
                    .fill(selected.isConnected ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.syntaxError)
                    .frame(width: 8, height: 8)
                Text(selected.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                    .lineLimit(1)
                Text(selected.engine.displayName)
                    .font(.caption2.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.syntaxConstant)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(OneMacVSCodeTheme.tabSelectedBackground, in: Capsule())

                Picker("View", selection: $db.workspaceViewMode) {
                    Text("Database Map").tag(0)
                    Text("Data Studio").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            } else {
                Text("Database Management")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
            }

            Spacer()

            if let selected = db.selectedDatabase {
                let isSystem = DatabaseServiceManager.isSystemDatabase(selected.name)

                Button("Live Database") {
                    db.openLiveDatabase(selected)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Menu {
                    Button("Export .sql…") {
                        db.exportDatabaseWithPanel(selected)
                    }
                    Button("Import .sql…") {
                        db.importSQLWithPanel(selected)
                    }
                    Divider()
                    Button("Rename…") {
                        db.renameTargetDb = selected
                        db.renameNewName = selected.name
                    }
                    .disabled(isSystem)
                    Button("Delete Database…", role: .destructive) {
                        db.pendingDeleteDb = selected
                    }
                    .disabled(isSystem)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
                .help("More Database Actions")
            }

            // Section top-right corner arrow toggle for list pane
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                    db.showDatabaseListPane.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: db.showDatabaseListPane ? "chevron.left" : "chevron.right")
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
            .help(db.showDatabaseListPane ? "Hide Database List" : "Show Database List")
        }
    }

    // MARK: - Visual Database Map View (Same Clean Architecture Style as Project Map)

    private func databaseMapOverview(_ selected: ManagedDatabase) -> some View {
        let matchedService = db.services.first(where: { $0.engine == selected.engine })
        let matchedProfile = db.profile(for: selected.profileId)
        let details = db.schemaDetails?.database.id == selected.id ? db.schemaDetails : nil

        return ScrollView(showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(selected.name)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(OneMacVSCodeTheme.foreground)
                            if DatabaseServiceManager.isSystemDatabase(selected.name) {
                                Text("System Protected")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                        }
                        Text("\(ByteCountFormatter.string(fromByteCount: selected.sizeBytes, countStyle: .file))  •  \(selected.tableCount) tables  •  Click any table below to inspect records & schema")
                            .font(.caption)
                            .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    }
                    Spacer()
                }

                let cols = [GridItem(.adaptive(minimum: 250, maximum: 420), spacing: 12)]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                    // Node 1: Engine Service
                    if let svc = matchedService {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Circle()
                                    .fill(svc.isRunning ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.syntaxError)
                                    .frame(width: 8, height: 8)
                                Text("Engine • \(svc.displayName)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                                Spacer()
                                Text(svc.isRunning ? ":\(svc.port)" : "Stopped")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(svc.isRunning ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.placeholderForeground)
                            }
                            Text(svc.pid.map { "Active Process PID \($0)" } ?? "Not running")
                                .font(.caption2.monospaced())
                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                            HStack(spacing: 6) {
                                if svc.isRunning {
                                    Button("Restart") { db.requestServiceAction(svc, action: "restart") }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    Button("Stop", role: .destructive) { db.requestServiceAction(svc, action: "stop") }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                } else {
                                    Button("Start Engine") { db.requestServiceAction(svc, action: "start") }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.mini)
                                        .disabled(!svc.isInstalled)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                        )
                    }

                    // Node 2: Keychain Connection Profile
                    if let prof = matchedProfile {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Circle()
                                    .fill(OneMacVSCodeTheme.accent)
                                    .frame(width: 8, height: 8)
                                Text("Keychain Profile")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                                Spacer()
                                Button("Edit") {
                                    db.beginEditProfile(prof)
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(OneMacVSCodeTheme.syntaxConstant)
                            }
                            Text(prof.name)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(OneMacVSCodeTheme.foreground)
                            Text("\(prof.username)@\(prof.host):\(prof.port)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                        )
                    }

                    // Node 3: Connected ~/Projects
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Circle()
                                .fill(selected.connectedProjects.isEmpty ? OneMacVSCodeTheme.placeholderForeground : OneMacVSCodeTheme.syntaxType)
                                .frame(width: 8, height: 8)
                            Text("Connected Projects")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(OneMacVSCodeTheme.foreground)
                            Spacer()
                            Text("\(selected.connectedProjects.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        }
                        if selected.connectedProjects.isEmpty {
                            Text("No projects currently reference '\(selected.name)' in .env")
                                .font(.caption2)
                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(selected.connectedProjects, id: \.self) { projName in
                                        Text(projName)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(OneMacVSCodeTheme.syntaxType)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(OneMacVSCodeTheme.editorBackground, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                    )
                }

                // Tables Map Grid
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Tables Map")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                        Spacer()
                        Button("Open Data Studio") {
                            db.workspaceViewMode = 1
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(OneMacVSCodeTheme.accent)
                    }

                    if let details {
                        if details.tables.isEmpty {
                            Text("No tables in this database yet.")
                                .font(.caption)
                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                        } else {
                            let tableCols = [GridItem(.adaptive(minimum: 185, maximum: 260), spacing: 8)]
                            LazyVGrid(columns: tableCols, alignment: .leading, spacing: 7) {
                                ForEach(details.tables) { tbl in
                                    Button {
                                        db.selectedTable = tbl.name
                                        db.recordPage = 0
                                        db.workspaceViewMode = 1
                                        db.loadSchemaDetails(for: selected)
                                    } label: {
                                        HStack {
                                            Circle()
                                                .fill(OneMacVSCodeTheme.syntaxVariable)
                                                .frame(width: 6, height: 6)
                                            Text(tbl.name)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(OneMacVSCodeTheme.foreground)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(tbl.rowCount)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.65)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    } else {
                        ProgressView("Mapping tables…")
                    }
                }
            }
            .padding(14)
        }
        .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
    }

    // MARK: - Clean Data Studio Browser

    private func databaseStudioBrowser(_ selected: ManagedDatabase) -> some View {
        Group {
            if let details = db.schemaDetails, details.database.id == selected.id {
                HStack(spacing: 0) {
                    if db.showDatabaseTablesPane {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("TABLES (\(details.tables.count))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                                Spacer()
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                        db.showDatabaseTablesPane = false
                                    }
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                                }
                                .buttonStyle(.plain)
                            }

                            List(details.tables) { tbl in
                                let isTblSel = details.selectedTable == tbl.name
                                HStack {
                                    Text(tbl.name)
                                        .font(.caption.monospaced().weight(isTblSel ? .bold : .regular))
                                        .foregroundStyle(isTblSel ? Color.white : OneMacVSCodeTheme.foreground)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(tbl.rowCount)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                                }
                                .padding(.vertical, 3)
                                .padding(.horizontal, 6)
                                .background(isTblSel ? OneMacVSCodeTheme.accent.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    db.selectedTable = tbl.name
                                    db.recordPage = 0
                                    db.loadSchemaDetails(for: selected)
                                }
                            }
                            .listStyle(.inset)
                            .scrollContentBackground(.hidden)
                            .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .frame(width: db.databaseTablesWidth)

                        OneMacVerticalSplitHandle(width: $db.databaseTablesWidth, minWidth: 145, maxWidth: 320)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            if !db.showDatabaseTablesPane {
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                        db.showDatabaseTablesPane = true
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "chevron.right")
                                        Text("Tables")
                                    }
                                    .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            Picker("", selection: $db.inspectorTab) {
                                Text("Records").tag(0)
                                Text("Columns (\(details.columns.count))").tag(1)
                                Text("Indexes (\(details.indexes.count))").tag(2)
                                Text("Relations (\(details.foreignKeys.count))").tag(3)
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 380)

                            Spacer()

                            if db.inspectorTab == 0 {
                                TextField("Search records…", text: $db.recordSearchQuery)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 175)
                                    .onSubmit {
                                        db.recordPage = 0
                                        db.loadSchemaDetails(for: selected)
                                    }
                                Button("Search") {
                                    db.recordPage = 0
                                    db.loadSchemaDetails(for: selected)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        schemaSubTabContent(details, database: selected)
                    }
                    .padding(.leading, db.showDatabaseTablesPane ? 6 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ProgressView("Loading schema…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func schemaSubTabContent(_ details: DatabaseSchemaDetails, database: ManagedDatabase) -> some View {
        switch db.inspectorTab {
        case 0:
            let page = details.recordsPage
            VStack(alignment: .leading, spacing: 6) {
                if page.columns.isEmpty {
                    ContentUnavailableView("No Records or Table Selected", systemImage: "tablecells")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(Array(page.columns.enumerated()), id: \.offset) { _, col in
                                    Text(col)
                                        .font(.caption.bold().monospaced())
                                        .foregroundStyle(OneMacVSCodeTheme.syntaxVariable)
                                        .frame(width: 150, alignment: .leading)
                                        .padding(7)
                                        .background(OneMacVSCodeTheme.headerBackground)
                                }
                            }
                            ForEach(Array(page.rows.enumerated()), id: \.offset) { rIdx, row in
                                HStack(spacing: 0) {
                                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                        Text(cell ?? "NULL")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(cell == nil ? OneMacVSCodeTheme.placeholderForeground : OneMacVSCodeTheme.foreground)
                                            .frame(width: 150, alignment: .leading)
                                            .lineLimit(1)
                                            .padding(7)
                                    }
                                }
                                .background(rIdx % 2 == 0 ? OneMacVSCodeTheme.editorBackground : OneMacVSCodeTheme.sideBarBackground)
                                Divider().overlay(OneMacVSCodeTheme.border)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                    )

                    HStack {
                        Text("\(page.totalRows) total rows")
                            .font(.caption)
                            .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                        Spacer()
                        Button("Previous") {
                            if db.recordPage > 0 {
                                db.recordPage -= 1
                                db.loadSchemaDetails(for: database)
                            }
                        }
                        .disabled(db.recordPage == 0)
                        .controlSize(.small)

                        Text("Page \(db.recordPage + 1)")
                            .font(.caption.monospacedDigit())

                        Button("Next") {
                            db.recordPage += 1
                            db.loadSchemaDetails(for: database)
                        }
                        .disabled((db.recordPage + 1) * page.pageSize >= page.totalRows)
                        .controlSize(.small)
                    }
                }
            }

        case 1:
            List(details.columns) { col in
                HStack {
                    Text(col.name).font(.body.monospaced().weight(.semibold)).frame(width: 190, alignment: .leading)
                    Text(col.dataType).font(.caption.monospaced()).foregroundStyle(OneMacVSCodeTheme.syntaxType).frame(width: 140, alignment: .leading)
                    if col.isPrimaryKey {
                        Text("PK").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(OneMacVSCodeTheme.accent.opacity(0.28), in: Capsule())
                    }
                    Text(col.isNullable ? "NULL" : "NOT NULL").font(.caption2).foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    Spacer()
                    if let def = col.defaultValue {
                        Text("Default: \(def)").font(.caption2.monospaced()).foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        case 2:
            List(details.indexes) { ix in
                HStack {
                    Text(ix.name).font(.body.monospaced().weight(.medium))
                    Spacer()
                    Text(ix.columns.joined(separator: ", ")).font(.caption.monospaced()).foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    if ix.isPrimary {
                        Text("PRIMARY").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(OneMacVSCodeTheme.accent.opacity(0.28), in: Capsule())
                    } else if ix.isUnique {
                        Text("UNIQUE").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(OneMacVSCodeTheme.runningGreen.opacity(0.28), in: Capsule())
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        default:
            List(details.foreignKeys) { fk in
                HStack {
                    Text(fk.columnName).font(.body.monospaced().weight(.semibold))
                    Image(systemName: "arrow.right")
                    Text("\(fk.referencedTable).\(fk.referencedColumn)").font(.body.monospaced()).foregroundStyle(OneMacVSCodeTheme.syntaxConstant)
                    Spacer()
                    Text(fk.constraintName).font(.caption2).foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Sheets

    private var createDatabaseSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create New Database")
                .font(.headline)
            Picker("Connection", selection: $db.newDbProfileId) {
                ForEach(db.profiles) { prof in
                    Text("\(prof.name) (\(prof.engine.displayName))").tag(prof.id)
                }
            }
            TextField("Database Name (e.g. my_app_db)", text: $db.newDbName)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { db.showCreateDbSheet = false }.buttonStyle(.bordered)
                Button("Create Database") { db.createNewDatabase() }
                    .buttonStyle(.borderedProminent)
                    .disabled(db.newDbName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var renameDatabaseSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Database '\(db.renameTargetDb?.name ?? "")'")
                .font(.headline)
            TextField("New Database Name", text: $db.renameNewName)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { db.renameTargetDb = nil }.buttonStyle(.bordered)
                Button("Rename") { db.performRenameDatabase() }
                    .buttonStyle(.borderedProminent)
                    .disabled(db.renameNewName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var editConnectionSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Database Connection (macOS Keychain)")
                .font(.headline)
            TextField("Name", text: $db.editProfileName).textFieldStyle(.roundedBorder)
            HStack {
                TextField("Host", text: $db.editProfileHost).textFieldStyle(.roundedBorder)
                TextField("Port", text: $db.editProfilePort).textFieldStyle(.roundedBorder).frame(width: 90)
            }
            TextField("Username", text: $db.editProfileUsername).textFieldStyle(.roundedBorder)
            SecureField("Password (stored in macOS Keychain)", text: $db.editProfilePassword)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { db.editingProfile = nil }.buttonStyle(.bordered)
                Button("Save & Test Connection") { db.saveEditedProfile() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
