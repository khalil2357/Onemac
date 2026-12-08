import SwiftUI
import AppKit

public struct GitHubRootView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !github.isAuthenticated {
                authView
            } else {
                authenticatedHeader
                if let msg = github.statusMessage {
                    banner(text: msg, isError: false) { github.statusMessage = nil }
                }
                if let err = github.errorMessage {
                    banner(text: err, isError: true) { github.errorMessage = nil }
                }
                sectionContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $github.showAddAccountSheet) {
            addAccountSheetView
        }
        .alert(
            "Remove GitHub Account?",
            isPresented: Binding(
                get: { github.pendingRemoveAccount != nil },
                set: { shown in if !shown { github.pendingRemoveAccount = nil } }
            ),
            presenting: github.pendingRemoveAccount
        ) { account in
            Button("Remove @\(account.login)", role: .destructive) {
                github.removeAccount(account)
            }
            Button("Cancel", role: .cancel) {
                github.pendingRemoveAccount = nil
            }
        } message: { account in
            Text("This removes @\(account.login) and deletes its saved token from your macOS Keychain.")
        }
    }

    // MARK: - Auth Screen

    private var authView: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text("Connect GitHub to OneMac")
                        .font(.title.bold())
                    Text("Manage repositories, commits, PRs, Actions, SSH keys, secrets, and local Git repositories securely with macOS Keychain.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }
                .padding(.top, 20)

                if let msg = github.statusMessage {
                    banner(text: msg, isError: false) { github.statusMessage = nil }
                        .frame(maxWidth: 540)
                }
                if let err = github.errorMessage {
                    banner(text: err, isError: true) { github.errorMessage = nil }
                        .frame(maxWidth: 540)
                }

                if !github.savedAccounts.isEmpty {
                    savedAccountsAuthCard
                }

                oauthDeviceCard
                tokenSignInCard
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
        }
    }

    private var savedAccountsAuthCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Saved GitHub Accounts", systemImage: "person.2.fill")
                .font(.headline)

            ForEach(github.savedAccounts) { account in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("@\(account.login)")
                            .font(.subheadline.weight(.semibold))
                        if let name = account.name, !name.isEmpty {
                            Text(name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Connect") {
                        github.switchAccount(account)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Remove", role: .destructive) {
                        github.pendingRemoveAccount = account
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: 540, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private var addAccountSheetView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add GitHub Account")
                        .font(.title2.bold())
                    Text("Sign in with OAuth Device Flow or a Personal Access Token. Existing accounts stay saved in Keychain.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    github.cancelOAuthDeviceFlow()
                    github.showAddAccountSheet = false
                }
                .buttonStyle(.bordered)
            }

            if let err = github.errorMessage {
                banner(text: err, isError: true) { github.errorMessage = nil }
            }

            ScrollView {
                VStack(spacing: 14) {
                    oauthDeviceCard
                    tokenSignInCard
                }
            }
        }
        .padding(20)
        .frame(width: 600, height: 420)
    }

    private var oauthDeviceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("GitHub OAuth (Device Flow)", systemImage: "person.badge.key.fill")
                .font(.headline)
            Text("Enter your GitHub OAuth App Client ID (with Device Flow enabled in GitHub Developer Settings) to sign in via browser.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                TextField("GitHub OAuth Client ID (e.g. Ov23li...)", text: $github.oauthClientId)
                    .textFieldStyle(.roundedBorder)
                if github.isAuthenticating && github.deviceFlowUserCode != nil {
                    Button("Cancel") {
                        github.cancelOAuthDeviceFlow()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("Sign in with GitHub") {
                        github.startOAuthDeviceFlow()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(github.oauthClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || github.isAuthenticating)
                }
            }

            if let code = github.deviceFlowUserCode {
                HStack(spacing: 12) {
                    Text("Enter code on GitHub:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(code)
                        .font(.title3.monospaced().bold())
                        .textSelection(.enabled)
                    Button("Copy Code") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                    ProgressView().controlSize(.small)
                }
                .padding(10)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .frame(maxWidth: 540, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private var tokenSignInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Connect with GitHub Access Token", systemImage: "lock.shield")
                .font(.headline)
            Text("Stored encrypted in your macOS Keychain (com.onemac.github). Never written to plain files or exposed.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                SecureField("ghp_... or github_pat_...", text: $github.tokenInput)
                    .textFieldStyle(.roundedBorder)
                Button("Connect") {
                    github.authenticateWithTokenInput()
                }
                .buttonStyle(.borderedProminent)
                .disabled(github.tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || github.isAuthenticating)
            }
        }
        .padding(16)
        .frame(maxWidth: 540, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Authenticated Header

    private var activeSavedAccount: GitHubSavedAccount? {
        guard let login = github.currentUser?.login else { return nil }
        return github.savedAccounts.first(where: { $0.id == login.lowercased() })
            ?? GitHubSavedAccount(login: login, name: github.currentUser?.name, avatarUrl: github.currentUser?.avatarUrl ?? "")
    }

    private var authenticatedHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("GitHub")
                            .font(.title2.bold())

                        if let user = github.currentUser {
                            Menu {
                                ForEach(github.savedAccounts) { account in
                                    Button {
                                        if account.id != user.login.lowercased() {
                                            github.switchAccount(account)
                                        }
                                    } label: {
                                        if account.id == user.login.lowercased() {
                                            Label("@\(account.login) (Active)", systemImage: "checkmark")
                                        } else {
                                            Text("@\(account.login)")
                                        }
                                    }
                                }

                                Divider()

                                Button {
                                    github.openAddAccountSheet()
                                } label: {
                                    Label("Add New Account...", systemImage: "person.badge.plus")
                                }

                                if let active = activeSavedAccount {
                                    Button(role: .destructive) {
                                        github.pendingRemoveAccount = active
                                    } label: {
                                        Label("Remove @\(active.login)...", systemImage: "trash")
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("@\(user.login)")
                                    Image(systemName: "chevron.down")
                                        .font(.caption2)
                                }
                            }
                            .menuStyle(.borderedButton)
                            .fixedSize()
                        }

                        if let rl = github.rateLimit {
                            Text("API \(rl.remaining)/\(rl.limit)")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                        }
                    }
                    if let repo = github.selectedRepo {
                        Text("Active: \(repo.fullName) (\(github.selectedBranch))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if github.isLoading {
                    ProgressView().controlSize(.small)
                }

                Picker("Scope", selection: Binding(
                    get: { github.selectedOrgLogin ?? "" },
                    set: { val in
                        github.selectedOrgLogin = val.isEmpty ? nil : val
                        Task { await github.refreshDashboardData() }
                    }
                )) {
                    Text("Personal + All").tag("")
                    ForEach(github.organizations) { org in
                        Text(org.login).tag(org.login)
                    }
                }
                .frame(width: 140)

                Button {
                    github.openAddAccountSheet()
                } label: {
                    Label("Add Account", systemImage: "person.badge.plus")
                }
                .buttonStyle(.bordered)

                if let active = activeSavedAccount {
                    Button(role: .destructive) {
                        github.pendingRemoveAccount = active
                    } label: {
                        Label("Remove Account", systemImage: "person.crop.circle.badge.minus")
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    Task { await github.refreshDashboardData() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(GitHubSection.allCases) { sec in
                        let selected = github.selectedSection == sec
                        Button {
                            github.selectedSection = sec
                            if sec == .securityAndSettings {
                                github.refreshSSHKeys()
                            }
                        } label: {
                            Label(sec.title, systemImage: sec.iconName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? Color.accentColor : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch github.selectedSection {
        case .repositories:
            GitHubReposSectionView(github: github)
        case .workspace:
            GitHubWorkspaceSectionView(github: github)
        case .pullRequestsAndIssues:
            GitHubPRsIssuesSectionView(github: github)
        case .actionsAndReleases:
            GitHubActionsReleasesSectionView(github: github)
        case .searchAndActivity:
            GitHubSearchActivitySectionView(github: github)
        case .securityAndSettings:
            GitHubSecuritySettingsSectionView(github: github)
        }
    }

    private func banner(text: String, isError: Bool, onDismiss: @escaping () -> Void) -> some View {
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
