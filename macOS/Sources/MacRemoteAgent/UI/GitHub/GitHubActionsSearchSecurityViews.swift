import SwiftUI
import AppKit

// MARK: - Actions, Releases, Tags & Deployments

public struct GitHubActionsReleasesSectionView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $github.actionsReleasesSubTab) {
                    Text("Actions (\(github.workflowRuns.count))").tag(0)
                    Text("Releases & Tags (\(github.releases.count))").tag(1)
                    Text("Deployments (\(github.deployments.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 460)
                Spacer()
                if github.actionsReleasesSubTab == 1 && github.selectedRepo != nil {
                    Button {
                        github.showCreateReleaseSheet = true
                    } label: {
                        Label("New Release", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            switch github.actionsReleasesSubTab {
            case 0: actionsView
            case 1: releasesAndTagsView
            default: deploymentsView
            }
        }
        .sheet(isPresented: $github.showWorkflowLogSheet) {
            WorkflowLogsSheet(github: github)
        }
        .sheet(isPresented: $github.showCreateReleaseSheet) {
            CreateReleaseSheet(github: github)
        }
    }

    private var actionsView: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Workflows (\(github.workflows.count))").font(.headline)
                List(github.workflows) { wf in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wf.name).font(.subheadline.weight(.medium))
                            Text(wf.path).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Run") { github.dispatchWorkflow(wf) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .listStyle(.inset)
            }
            .frame(width: 280)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Recent Workflow Runs").font(.headline)
                List(github.workflowRuns) { run in
                    HStack(spacing: 10) {
                        Image(systemName: runIcon(run))
                            .foregroundStyle(runColor(run))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(run.runNumber) \(run.displayTitle ?? run.name ?? "Run")")
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text("\(run.headBranch ?? "") • \(run.event ?? "") • \(run.conclusion ?? run.status ?? "")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Logs") { github.viewWorkflowLogs(run) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        if run.status == "in_progress" || run.status == "queued" {
                            Button("Cancel") { github.cancelWorkflow(run) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        } else {
                            Button("Re-run") { github.rerunWorkflow(run) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var releasesAndTagsView: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Releases (\(github.releases.count))").font(.headline)
                List(github.releases) { rel in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rel.name ?? rel.tagName).font(.body.weight(.semibold))
                                Text(rel.tagName)
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                                if rel.prerelease {
                                    Text("Pre-release").font(.caption2).foregroundStyle(.orange)
                                }
                            }
                            if let body = rel.body, !body.isEmpty {
                                Text(body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer()
                        Button("Open") {
                            if let url = URL(string: rel.htmlUrl) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Tags (\(github.tags.count))").font(.headline)
                List(github.tags) { tag in
                    HStack {
                        Label(tag.name, systemImage: "tag")
                            .font(.subheadline)
                        Spacer()
                        Text(String(tag.commit.sha.prefix(7)))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            }
            .frame(width: 260)
        }
    }

    @ViewBuilder
    private var deploymentsView: some View {
        if github.deployments.isEmpty {
            ContentUnavailableView("No Deployments", systemImage: "shippingbox", description: Text("No deployments recorded for this repository."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(github.deployments) { dep in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dep.environment).font(.body.weight(.semibold))
                        Text("Ref: \(dep.ref) • \(dep.description ?? "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(dep.createdAt).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
        }
    }

    private func runIcon(_ run: GitHubWorkflowRun) -> String {
        switch run.conclusion {
        case "success": return "checkmark.circle.fill"
        case "failure": return "xmark.circle.fill"
        case "cancelled": return "slash.circle"
        default: return "clock.fill"
        }
    }

    private func runColor(_ run: GitHubWorkflowRun) -> Color {
        switch run.conclusion {
        case "success": return .green
        case "failure": return .red
        case "cancelled": return .secondary
        default: return .orange
        }
    }
}

private struct WorkflowLogsSheet: View {
    @ObservedObject var github: GitHubCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Workflow Job Logs").font(.headline)
                Spacer()
                Button("Done") { github.showWorkflowLogSheet = false }.buttonStyle(.borderedProminent)
            }
            if !github.selectedRunJobs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(github.selectedRunJobs) { job in
                            Button("\(job.name) (\(job.conclusion ?? job.status))") {
                                github.loadJobLog(job)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            ScrollView {
                Text(github.workflowJobLogText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(10)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
        }
        .padding(18)
        .frame(width: 720, height: 500)
    }
}

private struct CreateReleaseSheet: View {
    @ObservedObject var github: GitHubCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Publish Release").font(.headline)
            TextField("Tag name (e.g. v1.2.0)", text: $github.newReleaseTag).textFieldStyle(.roundedBorder)
            TextField("Release title", text: $github.newReleaseName).textFieldStyle(.roundedBorder)
            TextEditor(text: $github.newReleaseBody)
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            Toggle("Pre-release", isOn: $github.newReleasePrerelease)
            HStack {
                Spacer()
                Button("Cancel") { github.showCreateReleaseSheet = false }
                Button("Publish") { github.createRelease() }
                    .buttonStyle(.borderedProminent)
                    .disabled(github.newReleaseTag.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

// MARK: - Global Search, Notifications & Contribution Activity

public struct GitHubSearchActivitySectionView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $github.searchSubTab) {
                Text("Global Search").tag(0)
                Text("Notifications (\(github.notifications.count))").tag(1)
                Text("Contribution Activity (\(github.activityEvents.count))").tag(2)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 520)

            switch github.searchSubTab {
            case 0: globalSearchView
            case 1: notificationsView
            default: activityView
            }
        }
    }

    private var globalSearchView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Search GitHub repositories or code…", text: $github.globalSearchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { github.executeGlobalSearch() }
                Picker("Type", selection: $github.globalSearchIsCode) {
                    Text("Repositories").tag(false)
                    Text("Code").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
                Button("Search") { github.executeGlobalSearch() }
                    .buttonStyle(.borderedProminent)
            }

            if github.globalSearchIsCode {
                List(github.globalCodeResults) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.path).font(.body.monospaced())
                            Text(item.repository.fullName).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open") {
                            if let url = URL(string: item.htmlUrl) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .listStyle(.inset)
            } else {
                List(github.globalRepoResults) { repo in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(repo.fullName).font(.body.weight(.semibold))
                            if let desc = repo.description {
                                Text(desc).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Text("★ \(repo.stargazersCount)").font(.caption.monospacedDigit())
                        Button("Inspect") {
                            Task {
                                await github.selectRepository(repo)
                                github.selectedSection = .repositories
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var notificationsView: some View {
        List(github.notifications) { item in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.subject.title).font(.body.weight(.medium))
                    Text("\(item.repository.fullName) • \(item.subject.type) • \(item.reason)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Mark Read") { github.markNotificationRead(item) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .listStyle(.inset)
    }

    private var activityView: some View {
        List(github.activityEvents) { ev in
            HStack {
                Text(ev.type.replacingOccurrences(of: "Event", with: ""))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                Text(ev.repo.name).font(.body)
                Spacer()
                Text(ev.createdAt).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .listStyle(.inset)
    }
}

// MARK: - SSH Keys, Repository Secrets, AI Key & Account

public struct GitHubSecuritySettingsSectionView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Account Manager Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Signed in as @\(github.currentUser?.login ?? "")")
                                .font(.headline)
                            Text("Account tokens are stored securely in macOS Keychain (com.onemac.github).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            github.openAddAccountSheet()
                        } label: {
                            Label("Add New Account", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Sign Out", role: .destructive) {
                            github.signOut()
                        }
                        .buttonStyle(.bordered)
                    }

                    if !github.savedAccounts.isEmpty {
                        Divider()
                        Text("Saved Accounts")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)

                        ForEach(github.savedAccounts) { account in
                            let isCurrent = account.id == github.currentUser?.login.lowercased()
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("@\(account.login)")
                                            .font(.subheadline.weight(.semibold))
                                        if isCurrent {
                                            Text("Active")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                                        }
                                    }
                                    if let name = account.name, !name.isEmpty {
                                        Text(name)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if !isCurrent {
                                    Button("Switch") {
                                        github.switchAccount(account)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Button("Remove", role: .destructive) {
                                    github.pendingRemoveAccount = account
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                // SSH Key Management
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("SSH Key Management").font(.headline)
                        Spacer()
                        Button("Refresh Keys") { github.refreshSSHKeys() }.buttonStyle(.bordered)
                    }

                    HStack(spacing: 8) {
                        TextField("New local Ed25519 key name", text: $github.generateSSHKeyName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                        Button("Generate Ed25519 Key") { github.generateLocalSSHKey() }
                            .buttonStyle(.bordered)
                    }

                    if !github.localSSHKeys.isEmpty {
                        Text("Local ~/.ssh Public Keys").font(.caption.bold()).foregroundStyle(.secondary)
                        ForEach(github.localSSHKeys) { lk in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(lk.name).font(.subheadline.weight(.medium))
                                    Text(lk.fingerprint).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(lk.publicKeyContent, forType: .string)
                                    github.statusMessage = "Copied \(lk.name).pub to clipboard"
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                Button("Use to Upload") {
                                    github.newSSHTitle = "OneMac (\(lk.name))"
                                    github.newSSHKeyText = lk.publicKeyContent
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    Divider()

                    HStack(spacing: 8) {
                        TextField("Key title", text: $github.newSSHTitle).textFieldStyle(.roundedBorder).frame(width: 180)
                        TextField("ssh-ed25519 AAAA...", text: $github.newSSHKeyText).textFieldStyle(.roundedBorder)
                        Button("Add to GitHub") { github.uploadSSHKeyToGitHub() }
                            .buttonStyle(.borderedProminent)
                            .disabled(github.newSSHTitle.isEmpty || github.newSSHKeyText.isEmpty)
                    }

                    ForEach(github.githubSSHKeys) { gk in
                        HStack {
                            Text(gk.title).font(.subheadline)
                            Spacer()
                            Button("Delete", role: .destructive) { github.deleteGitHubSSHKey(gk) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                // Repository Secrets Management
                if let repo = github.selectedRepo {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Actions Secrets — \(repo.fullName)").font(.headline)
                        Text("Secret values are encrypted client-side with Curve25519 + XSalsa20-Poly1305 before uploading.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("SECRET_NAME", text: $github.newSecretName).textFieldStyle(.roundedBorder).frame(width: 200)
                            SecureField("Secret value", text: $github.newSecretValue).textFieldStyle(.roundedBorder)
                            Button("Save Encrypted Secret") { github.saveRepoSecret() }
                                .buttonStyle(.borderedProminent)
                                .disabled(github.newSecretName.isEmpty || github.newSecretValue.isEmpty)
                        }

                        ForEach(github.repoSecrets) { sec in
                            HStack {
                                Text(sec.name).font(.body.monospaced())
                                Spacer()
                                Text("Updated \(sec.updatedAt)").font(.caption2).foregroundStyle(.secondary)
                                Button("Delete", role: .destructive) { github.deleteRepoSecret(sec) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }

                // AI Commit & Code Review Assistant Keychain Setting
                VStack(alignment: .leading, spacing: 8) {
                    Text("AI Assistant (Optional OpenAI Key)").font(.headline)
                    Text("Local diff analysis works offline. Optionally store an OpenAI API key in Keychain for LLM-enhanced commit messages & PR reviews.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        SecureField("sk-...", text: $github.aiApiKeyInput).textFieldStyle(.roundedBorder)
                        Button("Save AI Key") { github.saveAIKey() }
                            .buttonStyle(.borderedProminent)
                            .disabled(github.aiApiKeyInput.isEmpty)
                        if github.hasStoredAiKey {
                            Button("Remove AI Key", role: .destructive) { github.removeAIKey() }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}
