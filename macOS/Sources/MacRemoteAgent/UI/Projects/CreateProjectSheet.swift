import SwiftUI

public struct CreateProjectSheet: View {
    @ObservedObject var hub: ProjectHubCoordinator
    @ObservedObject var db: DatabaseCoordinator

    public init(hub: ProjectHubCoordinator, db: DatabaseCoordinator) {
        self.hub = hub
        self.db = db
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create New Project in ~/Projects")
                        .font(.title2.bold())
                    Text("Scaffolds inside ~/Projects cleanly with optional automatic database provisioning.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") {
                    hub.showCreateSheet = false
                }
                .buttonStyle(.bordered)
                .disabled(hub.isCreatingProject)
            }

            if let err = hub.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            Form {
                TextField("Project Name (e.g. my-saas-app)", text: $hub.createName)
                    .textFieldStyle(.roundedBorder)

                if !hub.createName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let trimmed = hub.createName.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text("Target directory: ~/Projects/\(trimmed)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Picker("Framework", selection: $hub.createFramework) {
                    ForEach(ProjectFramework.creatableFrameworks) { fw in
                        Text(fw.displayName).tag(fw)
                    }
                }

                if !hub.templates.isEmpty {
                    Picker("Template (Optional)", selection: Binding(
                        get: { hub.createSelectedTemplate?.id.uuidString ?? "" },
                        set: { rawId in
                            if let tmpl = hub.templates.first(where: { $0.id.uuidString == rawId }) {
                                hub.createSelectedTemplate = tmpl
                                hub.createFramework = tmpl.framework
                                hub.createDatabaseOption = tmpl.databaseOption
                            } else {
                                hub.createSelectedTemplate = nil
                            }
                        }
                    )) {
                        Text("None (Clean Scaffold)").tag("")
                        ForEach(hub.templates) { t in
                            Text("\(t.name) (\(t.framework.displayName))").tag(t.id.uuidString)
                        }
                    }
                }

                if hub.createFramework == .laravel || hub.createFramework == .php {
                    Section("Automatic Database Setup") {
                        Picker("Database Engine", selection: $hub.createDatabaseOption) {
                            Text("None").tag(ProjectDatabaseOption.none)
                            Text("MySQL").tag(ProjectDatabaseOption.mysql)
                            Text("MariaDB").tag(ProjectDatabaseOption.mariadb)
                            Text("PostgreSQL").tag(ProjectDatabaseOption.postgresql)
                        }
                        .pickerStyle(.segmented)

                        if let engine = hub.createDatabaseOption.engineType {
                            let matchingProfiles = db.profiles.filter { $0.engine == engine }
                            if !matchingProfiles.isEmpty {
                                Picker("Connection", selection: $hub.createDbProfileId) {
                                    ForEach(matchingProfiles) { p in
                                        Text("\(p.name) (\(p.username)@\(p.host):\(p.port))").tag(p.id)
                                    }
                                }
                            }

                            let previewDb = DatabaseServiceManager.sanitizedDatabaseIdentifier(
                                from: hub.createName.isEmpty ? "my_app" : hub.createName
                            )
                            Text("Database Name: \(previewDb) (auto-starts \(engine.displayName), configures .env & verifies connection)")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if hub.createFramework == .laravel {
                                Toggle("Run Laravel migrations (`php artisan migrate`)", isOn: $hub.createRunMigrations)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(maxHeight: 280)

            if hub.createNeedsDbOverwritePrompt {
                VStack(alignment: .leading, spacing: 8) {
                    Label(hub.createOverwritePromptMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    HStack(spacing: 12) {
                        Toggle("Confirm overwrite existing database / .env", isOn: Binding(
                            get: { hub.createConfirmOverwriteDb && hub.createConfirmOverwriteEnv },
                            set: { val in
                                hub.createConfirmOverwriteDb = val
                                hub.createConfirmOverwriteEnv = val
                            }
                        ))
                        .font(.caption)
                    }
                }
                .padding(10)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            if !hub.createProgressLog.isEmpty {
                ScrollView {
                    Text(hub.createProgressLog)
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(height: 120)
                .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                if hub.isCreatingProject {
                    ProgressView().controlSize(.small)
                    Text("Scaffolding project…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    hub.createProjectFromWizard()
                } label: {
                    Text(hub.createNeedsDbOverwritePrompt && hub.createConfirmOverwriteDb ? "Overwrite & Create Project" : "Create Project")
                }
                .buttonStyle(.borderedProminent)
                .disabled(hub.createName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hub.isCreatingProject)
            }
        }
        .padding(20)
        .frame(width: 620, height: 560)
        .onChange(of: hub.createDatabaseOption) { _, newOpt in
            if let engine = newOpt.engineType,
               let match = db.profiles.first(where: { $0.engine == engine }) {
                hub.createDbProfileId = match.id
            }
        }
    }
}
