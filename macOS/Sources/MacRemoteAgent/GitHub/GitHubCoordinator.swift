import Foundation
import SwiftUI
import AppKit

@MainActor
public final class GitHubCoordinator: ObservableObject {
    // Auth & Session
    @Published public var isAuthenticated = false
    @Published public var isAuthenticating = false
    @Published public var currentUser: GitHubUser?
    @Published public var savedAccounts: [GitHubSavedAccount] = []
    @Published public var activeAccountLogin: String? = nil
    @Published public var showAddAccountSheet = false
    @Published public var pendingRemoveAccount: GitHubSavedAccount? = nil
    @Published public var organizations: [GitHubOrg] = []
    @Published public var selectedOrgLogin: String? = nil
    @Published public var rateLimit: GitHubRateLimit?

    @Published public var oauthClientId: String = GitHubAuthService.savedClientId()
    @Published public var tokenInput: String = ""
    @Published public var deviceFlowUserCode: String? = nil
    @Published public var deviceFlowVerificationUrl: String? = nil

    // Navigation & Feedback
    @Published public var selectedSection: GitHubSection = .repositories
    @Published public var isLoading = false
    @Published public var statusMessage: String? = nil
    @Published public var errorMessage: String? = nil

    // Repositories & Analytics
    @Published public var repositories: [GitHubRepo] = []
    @Published public var repoSearchQuery = ""
    @Published public var selectedRepo: GitHubRepo? = nil
    @Published public var repoLanguages: [String: Int] = [:]
    @Published public var repoContributors: [GitHubContributor] = []

    // Create / Edit / Delete Repo
    @Published public var showCreateRepoSheet = false
    @Published public var newRepoName = ""
    @Published public var newRepoDescription = ""
    @Published public var newRepoPrivate = true
    @Published public var newRepoAutoInit = true

    @Published public var showEditRepoSheet = false
    @Published public var editRepoDescription = ""
    @Published public var editRepoPrivate = false
    @Published public var editRepoDefaultBranch = ""
    @Published public var editRepoArchived = false
    @Published public var showDeleteRepoConfirmation = false
    @Published public var deleteRepoConfirmName = ""

    // Branches, Commits & Remote Files
    @Published public var branches: [GitHubBranch] = []
    @Published public var selectedBranch: String = "main"
    @Published public var newBranchName = ""
    @Published public var mergeHeadBranch = ""
    @Published public var commits: [GitHubCommit] = []

    @Published public var currentRemotePath = ""
    @Published public var remoteFiles: [GitHubContentItem] = []
    @Published public var editingRemoteFile: GitHubContentItem? = nil
    @Published public var remoteFileEditorContent = ""
    @Published public var remoteFileCommitMessage = ""
    @Published public var showNewRemoteFileSheet = false
    @Published public var newRemoteFilePath = ""
    @Published public var newRemoteFileContent = ""
    @Published public var newRemoteFileMessage = "feat: add file"
    @Published public var pendingDeleteRemoteFile: GitHubContentItem? = nil

    // Local Git Workspace, Visual Graph, Conflicts & Terminal
    @Published public var localRepoURL: URL? = nil
    @Published public var localStatus: LocalGitStatus? = nil
    @Published public var localDiffText = ""
    @Published public var commitMessageDraft = ""
    @Published public var localGraphNodes: [GitGraphNode] = []
    @Published public var activeConflictFile: GitConflictFile? = nil
    @Published public var terminalCommandInput = "git status"
    @Published public var terminalOutputLog = ""
    @Published public var localBranchInput = ""
    @Published public var workspaceSubTab: Int = 0 // 0=Changes, 1=Remote Files, 2=Graph, 3=Conflicts, 4=Terminal

    // PRs, Issues, Discussions
    @Published public var pullRequests: [GitHubPullRequest] = []
    @Published public var selectedPR: GitHubPullRequest? = nil
    @Published public var prFiles: [GitHubPRFile] = []
    @Published public var prReviewBody = ""
    @Published public var prAIReviewSummary = ""
    @Published public var prAIFindings: [CodeReviewFinding] = []
    @Published public var showCreatePRSheet = false
    @Published public var newPRTitle = ""
    @Published public var newPRBody = ""
    @Published public var newPRHead = ""
    @Published public var newPRBase = ""

    @Published public var issues: [GitHubIssue] = []
    @Published public var showCreateIssueSheet = false
    @Published public var newIssueTitle = ""
    @Published public var newIssueBody = ""
    @Published public var issueCommentTarget: GitHubIssue? = nil
    @Published public var issueCommentDraft = ""

    @Published public var discussions: [GitHubDiscussion] = []
    @Published public var discussionCommentTarget: GitHubDiscussion? = nil
    @Published public var discussionCommentDraft = ""
    @Published public var prIssueSubTab: Int = 0 // 0=PRs, 1=Issues, 2=Discussions

    // Actions, Releases, Tags & Deployments
    @Published public var workflows: [GitHubWorkflow] = []
    @Published public var workflowRuns: [GitHubWorkflowRun] = []
    @Published public var selectedRunJobs: [GitHubWorkflowJob] = []
    @Published public var workflowJobLogText = ""
    @Published public var showWorkflowLogSheet = false

    @Published public var releases: [GitHubRelease] = []
    @Published public var tags: [GitHubTag] = []
    @Published public var deployments: [GitHubDeployment] = []
    @Published public var showCreateReleaseSheet = false
    @Published public var newReleaseTag = ""
    @Published public var newReleaseName = ""
    @Published public var newReleaseBody = ""
    @Published public var newReleasePrerelease = false
    @Published public var actionsReleasesSubTab: Int = 0 // 0=Actions, 1=Releases & Tags, 2=Deployments

    // Global Search, Notifications & Activity
    @Published public var globalSearchQuery = ""
    @Published public var globalSearchIsCode = false
    @Published public var globalRepoResults: [GitHubRepo] = []
    @Published public var globalCodeResults: [GitHubCodeSearchItem] = []
    @Published public var notifications: [GitHubNotification] = []
    @Published public var activityEvents: [GitHubEvent] = []
    @Published public var searchSubTab: Int = 0 // 0=Global Search, 1=Notifications, 2=Activity

    // SSH Keys, Secrets & AI Settings
    @Published public var githubSSHKeys: [GitHubSSHKey] = []
    @Published public var localSSHKeys: [LocalSSHKey] = []
    @Published public var newSSHTitle = ""
    @Published public var newSSHKeyText = ""
    @Published public var generateSSHKeyName = "id_ed25519_onemac"

    @Published public var repoSecrets: [GitHubSecretItem] = []
    @Published public var newSecretName = ""
    @Published public var newSecretValue = ""

    @Published public var aiApiKeyInput = ""
    @Published public var hasStoredAiKey = false

    private let api = GitHubAPIClient()
    private var deviceFlowTask: Task<Void, Never>?
    private let keychainService: String
    private let defaults: UserDefaults

    public init(
        autoRestoreSession: Bool = true,
        keychainService: String = GitHubKeychainStore.defaultService,
        defaults: UserDefaults = .standard
    ) {
        self.keychainService = keychainService
        self.defaults = defaults
        localSSHKeys = LocalGitService.listLocalSSHKeys()
        savedAccounts = GitHubKeychainStore.loadSavedAccounts(defaults: defaults)
        activeAccountLogin = GitHubKeychainStore.loadActiveAccountLogin(defaults: defaults)

        guard autoRestoreSession else { return }

        hasStoredAiKey = !(GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.aiApiKeyAccount, service: keychainService) ?? "").isEmpty

        let initialToken: String? = {
            if let login = activeAccountLogin,
               let accountToken = GitHubKeychainStore.loadAccountToken(for: login, service: keychainService),
               !accountToken.isEmpty {
                return accountToken
            }
            if let legacyToken = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount, service: keychainService),
               !legacyToken.isEmpty {
                return legacyToken
            }
            if let firstAccount = savedAccounts.first,
               let firstToken = GitHubKeychainStore.loadAccountToken(for: firstAccount.login, service: keychainService),
               !firstToken.isEmpty {
                return firstToken
            }
            return nil
        }()

        if let initialToken {
            Task {
                await authenticateWithExistingToken(initialToken)
            }
        }
    }

    public var filteredRepositories: [GitHubRepo] {
        let q = repoSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return repositories }
        return repositories.filter {
            $0.fullName.lowercased().contains(q)
                || ($0.description?.lowercased().contains(q) ?? false)
                || ($0.language?.lowercased().contains(q) ?? false)
        }
    }

    // MARK: - Auth

    public func authenticateWithTokenInput() {
        let trimmed = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Enter a valid GitHub OAuth or Personal Access Token."
            return
        }
        tokenInput = ""
        Task {
            await authenticateWithExistingToken(trimmed)
        }
    }

    public func startOAuthDeviceFlow() {
        deviceFlowTask?.cancel()
        errorMessage = nil
        statusMessage = nil
        isAuthenticating = true

        let cid = oauthClientId
        deviceFlowTask = Task {
            do {
                let codeResp = try await GitHubAuthService.startDeviceFlow(clientId: cid)
                deviceFlowUserCode = codeResp.userCode
                deviceFlowVerificationUrl = codeResp.verificationUri
                if let url = URL(string: codeResp.verificationUri) {
                    NSWorkspace.shared.open(url)
                }

                let token = try await GitHubAuthService.pollDeviceFlowToken(
                    clientId: cid,
                    deviceCode: codeResp.deviceCode,
                    intervalSeconds: codeResp.interval,
                    expiresInSeconds: codeResp.expiresIn
                )
                deviceFlowUserCode = nil
                deviceFlowVerificationUrl = nil
                await authenticateWithExistingToken(token)
            } catch is CancellationError {
                isAuthenticating = false
            } catch {
                isAuthenticating = false
                deviceFlowUserCode = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    public func cancelOAuthDeviceFlow() {
        deviceFlowTask?.cancel()
        deviceFlowTask = nil
        isAuthenticating = false
        deviceFlowUserCode = nil
    }

    public func openAddAccountSheet() {
        errorMessage = nil
        tokenInput = ""
        deviceFlowUserCode = nil
        showAddAccountSheet = true
    }

    public func authenticateWithExistingToken(_ token: String) async {
        isAuthenticating = true
        errorMessage = nil
        let previousLogin = currentUser?.login
        let previousToken = previousLogin.flatMap { GitHubKeychainStore.loadAccountToken(for: $0, service: keychainService) }
            ?? GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount, service: keychainService)

        await api.setToken(token)
        do {
            let user = try await api.fetchAuthenticatedUser()
            if previousLogin?.lowercased() != user.login.lowercased() {
                resetSessionData()
            }
            try? GitHubKeychainStore.saveSecret(token, account: GitHubKeychainStore.oauthTokenAccount, service: keychainService)
            try? GitHubKeychainStore.saveAccountToken(token, for: user.login, service: keychainService)
            upsertSavedAccount(from: user)
            GitHubKeychainStore.saveActiveAccountLogin(user.login, defaults: defaults)

            self.activeAccountLogin = user.login
            self.currentUser = user
            self.isAuthenticated = true
            self.isAuthenticating = false
            self.showAddAccountSheet = false
            await refreshDashboardData()
        } catch {
            if self.currentUser != nil, let previousToken, !previousToken.isEmpty {
                await api.setToken(previousToken)
            }
            self.isAuthenticating = false
            if self.currentUser == nil {
                self.isAuthenticated = false
            }
            self.errorMessage = error.localizedDescription
        }
    }

    public func switchAccount(_ account: GitHubSavedAccount) {
        guard let token = GitHubKeychainStore.loadAccountToken(for: account.login, service: keychainService), !token.isEmpty else {
            errorMessage = "Saved Keychain token for @\(account.login) is unavailable. Add the account again."
            return
        }
        statusMessage = nil
        errorMessage = nil
        Task {
            await authenticateWithExistingToken(token)
            if self.currentUser?.login.lowercased() == account.login.lowercased() {
                self.statusMessage = "Switched GitHub account to @\(account.login)."
            }
        }
    }

    public func removeAccount(_ account: GitHubSavedAccount) {
        GitHubKeychainStore.deleteAccountToken(for: account.login, service: keychainService)
        savedAccounts.removeAll { $0.id == account.id }
        GitHubKeychainStore.saveSavedAccounts(savedAccounts, defaults: defaults)
        pendingRemoveAccount = nil

        let wasActive = currentUser?.login.lowercased() == account.login.lowercased()
            || activeAccountLogin?.lowercased() == account.login.lowercased()

        guard wasActive else {
            statusMessage = "Removed GitHub account @\(account.login)."
            return
        }

        GitHubKeychainStore.deleteSecret(account: GitHubKeychainStore.oauthTokenAccount, service: keychainService)
        resetSessionData()

        if let next = savedAccounts.first,
           let nextToken = GitHubKeychainStore.loadAccountToken(for: next.login, service: keychainService),
           !nextToken.isEmpty {
            Task {
                await authenticateWithExistingToken(nextToken)
                self.statusMessage = "Removed @\(account.login) and switched to @\(next.login)."
            }
        } else {
            Task { await api.setToken("") }
            isAuthenticated = false
            currentUser = nil
            activeAccountLogin = nil
            GitHubKeychainStore.saveActiveAccountLogin(nil, defaults: defaults)
            statusMessage = "Removed GitHub account @\(account.login)."
        }
    }

    public func signOut() {
        if let login = currentUser?.login ?? activeAccountLogin {
            GitHubKeychainStore.deleteAccountToken(for: login, service: keychainService)
            savedAccounts.removeAll { $0.id == login.lowercased() }
            GitHubKeychainStore.saveSavedAccounts(savedAccounts, defaults: defaults)
        }
        GitHubKeychainStore.deleteSecret(account: GitHubKeychainStore.oauthTokenAccount, service: keychainService)
        GitHubKeychainStore.saveActiveAccountLogin(nil, defaults: defaults)
        Task { await api.setToken("") }
        resetSessionData()
        isAuthenticated = false
        currentUser = nil
        activeAccountLogin = nil
        statusMessage = "Signed out and removed active token from Keychain."
    }

    public func upsertSavedAccount(from user: GitHubUser) {
        let existingDate = savedAccounts.first(where: { $0.id == user.login.lowercased() })?.addedAt
        let entry = GitHubSavedAccount(
            login: user.login,
            name: user.name,
            avatarUrl: user.avatarUrl,
            addedAt: existingDate ?? Date()
        )
        savedAccounts.removeAll { $0.id == entry.id }
        savedAccounts.insert(entry, at: 0)
        GitHubKeychainStore.saveSavedAccounts(savedAccounts, defaults: defaults)
    }

    private func resetSessionData() {
        repositories = []
        selectedRepo = nil
        selectedOrgLogin = nil
        organizations = []
        repoLanguages = [:]
        repoContributors = []
        branches = []
        commits = []
        remoteFiles = []
        pullRequests = []
        selectedPR = nil
        prFiles = []
        issues = []
        discussions = []
        workflows = []
        workflowRuns = []
        selectedRunJobs = []
        releases = []
        tags = []
        deployments = []
        notifications = []
        activityEvents = []
        githubSSHKeys = []
        repoSecrets = []
    }

    // MARK: - Dashboard Refresh & Repo Selection

    public func refreshDashboardData() async {
        guard isAuthenticated else { return }
        isLoading = true
        errorMessage = nil
        do {
            async let orgsTask = api.fetchOrganizations()
            async let reposTask = api.fetchUserRepositories(org: selectedOrgLogin)
            async let notifTask = api.fetchNotifications(all: false)
            let (orgs, repos, notifs) = try await (orgsTask, reposTask, notifTask)
            self.organizations = orgs
            self.repositories = repos
            self.notifications = notifs

            if let login = currentUser?.login {
                self.activityEvents = (try? await api.fetchUserEvents(login: login)) ?? []
            }
            self.rateLimit = await api.latestRateLimit

            if let current = selectedRepo, let refreshed = repos.first(where: { $0.id == current.id }) {
                await selectRepository(refreshed)
            } else if selectedRepo == nil, let first = repos.first {
                await selectRepository(first)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    public func selectRepository(_ repo: GitHubRepo) async {
        selectedRepo = repo
        selectedBranch = repo.defaultBranch
        currentRemotePath = ""
        errorMessage = nil

        if let boundPath = LocalGitService.savedLocalPath(forRepoFullName: repo.fullName) {
            localRepoURL = URL(fileURLWithPath: boundPath, isDirectory: true)
            refreshLocalGit()
        } else {
            localRepoURL = nil
            localStatus = nil
            localGraphNodes = []
        }

        await refreshSelectedRepoRemoteDetails()
    }

    public func refreshSelectedRepoRemoteDetails() async {
        guard let repo = selectedRepo else { return }
        let owner = repo.owner.login
        let name = repo.name
        isLoading = true

        do {
            async let br = api.fetchBranches(owner: owner, repo: name)
            async let langs = api.fetchLanguages(owner: owner, repo: name)
            async let contribs = api.fetchContributors(owner: owner, repo: name)
            async let coms = api.fetchCommits(owner: owner, repo: name, branch: selectedBranch)
            async let files = api.fetchDirectoryContents(owner: owner, repo: name, path: currentRemotePath, ref: selectedBranch)
            async let prs = api.fetchPullRequests(owner: owner, repo: name)
            async let iss = api.fetchIssues(owner: owner, repo: name)
            async let wfs = api.fetchWorkflows(owner: owner, repo: name)
            async let runs = api.fetchWorkflowRuns(owner: owner, repo: name)
            async let rels = api.fetchReleases(owner: owner, repo: name)
            async let tgs = api.fetchTags(owner: owner, repo: name)

            self.branches = try await br
            self.repoLanguages = (try? await langs) ?? [:]
            self.repoContributors = (try? await contribs) ?? []
            self.commits = (try? await coms) ?? []
            self.remoteFiles = (try? await files) ?? []
            self.pullRequests = (try? await prs) ?? []
            self.issues = (try? await iss) ?? []
            self.workflows = (try? await wfs) ?? []
            self.workflowRuns = (try? await runs) ?? []
            self.releases = (try? await rels) ?? []
            self.tags = (try? await tgs) ?? []
            self.deployments = (try? await api.fetchDeployments(owner: owner, repo: name)) ?? []
            self.discussions = (try? await api.fetchDiscussions(owner: owner, repo: name)) ?? []
            self.repoSecrets = (try? await api.fetchRepoSecrets(owner: owner, repo: name)) ?? []
            self.rateLimit = await api.latestRateLimit
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Repo CRUD & Clone

    public func createRepository() {
        let name = newRepoName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            do {
                let created = try await api.createRepository(
                    name: name,
                    description: newRepoDescription,
                    isPrivate: newRepoPrivate,
                    autoInit: newRepoAutoInit,
                    org: selectedOrgLogin
                )
                showCreateRepoSheet = false
                newRepoName = ""
                newRepoDescription = ""
                statusMessage = "Created repository \(created.fullName)"
                await refreshDashboardData()
                await selectRepository(created)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func prepareEditRepo() {
        guard let repo = selectedRepo else { return }
        editRepoDescription = repo.description ?? ""
        editRepoPrivate = repo.isPrivate
        editRepoDefaultBranch = repo.defaultBranch
        editRepoArchived = repo.archived ?? false
        showEditRepoSheet = true
    }

    public func commitEditRepo() {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let updated = try await api.updateRepository(
                    owner: repo.owner.login,
                    repo: repo.name,
                    description: editRepoDescription,
                    isPrivate: editRepoPrivate,
                    defaultBranch: editRepoDefaultBranch,
                    archived: editRepoArchived
                )
                showEditRepoSheet = false
                statusMessage = "Updated \(updated.fullName)"
                await refreshDashboardData()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func deleteSelectedRepository() {
        guard let repo = selectedRepo else { return }
        guard deleteRepoConfirmName == repo.name else {
            errorMessage = "Type '\(repo.name)' exactly to confirm deletion."
            return
        }
        Task {
            do {
                try await api.deleteRepository(owner: repo.owner.login, repo: repo.name)
                showDeleteRepoConfirmation = false
                deleteRepoConfirmName = ""
                selectedRepo = nil
                statusMessage = "Deleted repository \(repo.fullName)"
                await refreshDashboardData()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func cloneSelectedRepository() {
        guard let repo = selectedRepo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Clone Here"
        guard panel.runModal() == .OK, let parentURL = panel.url else { return }

        let token = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount)
        isLoading = true
        Task.detached(priority: .userInitiated) {
            do {
                let cloned = try LocalGitService.clone(
                    cloneURL: repo.cloneUrl,
                    intoParent: parentURL,
                    folderName: repo.name,
                    authToken: token
                )
                await MainActor.run {
                    LocalGitService.saveLocalPath(cloned.path, forRepoFullName: repo.fullName)
                    self.localRepoURL = cloned
                    self.isLoading = false
                    self.statusMessage = "Cloned \(repo.fullName) to \(cloned.path)"
                    self.refreshLocalGit()
                    self.selectedSection = .workspace
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func attachExistingLocalFolder() {
        guard let repo = selectedRepo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Select Local Git Folder"
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }
        LocalGitService.saveLocalPath(folderURL.path, forRepoFullName: repo.fullName)
        localRepoURL = folderURL
        refreshLocalGit()
    }

    // MARK: - Remote Files & Branches

    public func openRemoteDirectory(_ path: String) {
        currentRemotePath = path
        Task {
            guard let repo = selectedRepo else { return }
            do {
                remoteFiles = try await api.fetchDirectoryContents(
                    owner: repo.owner.login,
                    repo: repo.name,
                    path: path,
                    ref: selectedBranch
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func openRemoteFileForEditing(_ item: GitHubContentItem) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let full = try await api.fetchFileContent(
                    owner: repo.owner.login,
                    repo: repo.name,
                    path: item.path,
                    ref: selectedBranch
                )
                editingRemoteFile = full
                remoteFileEditorContent = full.decodedTextContent ?? "(Binary file cannot be edited as UTF-8 text)"
                remoteFileCommitMessage = "chore: update \(full.name)"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func saveRemoteFileEdit() {
        guard let repo = selectedRepo, let file = editingRemoteFile else { return }
        Task {
            do {
                try await api.upsertFile(
                    owner: repo.owner.login,
                    repo: repo.name,
                    path: file.path,
                    branch: selectedBranch,
                    message: remoteFileCommitMessage.isEmpty ? "chore: update \(file.name)" : remoteFileCommitMessage,
                    contentText: remoteFileEditorContent,
                    sha: file.sha
                )
                editingRemoteFile = nil
                statusMessage = "Committed changes to \(file.path) on \(selectedBranch)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func createRemoteFile() {
        guard let repo = selectedRepo else { return }
        let path = newRemoteFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return }
        Task {
            do {
                try await api.upsertFile(
                    owner: repo.owner.login,
                    repo: repo.name,
                    path: path,
                    branch: selectedBranch,
                    message: newRemoteFileMessage.isEmpty ? "feat: create \(path)" : newRemoteFileMessage,
                    contentText: newRemoteFileContent,
                    sha: nil
                )
                showNewRemoteFileSheet = false
                newRemoteFilePath = ""
                newRemoteFileContent = ""
                statusMessage = "Created \(path) on \(selectedBranch)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func confirmDeleteRemoteFile() {
        guard let repo = selectedRepo, let file = pendingDeleteRemoteFile else { return }
        pendingDeleteRemoteFile = nil
        Task {
            do {
                try await api.deleteFile(
                    owner: repo.owner.login,
                    repo: repo.name,
                    path: file.path,
                    branch: selectedBranch,
                    message: "chore: delete \(file.name)",
                    sha: file.sha
                )
                statusMessage = "Deleted \(file.path)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func createRemoteBranch() {
        guard let repo = selectedRepo,
              let baseBranch = branches.first(where: { $0.name == selectedBranch }) else { return }
        let name = newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            do {
                try await api.createBranch(owner: repo.owner.login, repo: repo.name, name: name, fromSha: baseBranch.commit.sha)
                newBranchName = ""
                selectedBranch = name
                statusMessage = "Created branch \(name)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func mergeRemoteBranch() {
        guard let repo = selectedRepo, !mergeHeadBranch.isEmpty else { return }
        Task {
            do {
                try await api.mergeBranches(
                    owner: repo.owner.login,
                    repo: repo.name,
                    base: selectedBranch,
                    head: mergeHeadBranch,
                    commitMessage: "Merge \(mergeHeadBranch) into \(selectedBranch)"
                )
                statusMessage = "Merged \(mergeHeadBranch) into \(selectedBranch)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Local Git, Graph, Conflicts, Terminal & AI Commit

    public func refreshLocalGit() {
        guard let dir = localRepoURL else { return }
        Task.detached(priority: .utility) {
            do {
                let status = try LocalGitService.status(at: dir)
                let diff = (try? LocalGitService.diff(at: dir, staged: false)) ?? ""
                let stagedDiff = (try? LocalGitService.diff(at: dir, staged: true)) ?? ""
                let combinedDiff = stagedDiff.isEmpty ? diff : "\(stagedDiff)\n\(diff)"
                let graph = (try? LocalGitService.commitGraph(at: dir, limit: 50)) ?? []
                await MainActor.run {
                    self.localStatus = status
                    self.localDiffText = combinedDiff
                    self.localGraphNodes = graph
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func stageFile(_ path: String) {
        guard let dir = localRepoURL else { return }
        do {
            try LocalGitService.stageFile(path, at: dir)
            refreshLocalGit()
        } catch { errorMessage = error.localizedDescription }
    }

    public func unstageFile(_ path: String) {
        guard let dir = localRepoURL else { return }
        do {
            try LocalGitService.unstageFile(path, at: dir)
            refreshLocalGit()
        } catch { errorMessage = error.localizedDescription }
    }

    public func stageAllAndCommit() {
        guard let dir = localRepoURL else { return }
        let msg = commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else {
            errorMessage = "Enter a commit message."
            return
        }
        do {
            try LocalGitService.stageAll(at: dir)
            try LocalGitService.commit(message: msg, at: dir)
            commitMessageDraft = ""
            statusMessage = "Committed changes locally."
            refreshLocalGit()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func suggestAICommitMessage() {
        guard let status = localStatus else { return }
        Task {
            let suggestion = await GitHubAIAssistant.suggestCommitMessage(
                diffText: localDiffText,
                changedFiles: status.changes,
                branchName: status.currentBranch
            )
            commitMessageDraft = suggestion.fullMessage
        }
    }

    public func runLocalPush() {
        guard let dir = localRepoURL else { return }
        let token = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount)
        isLoading = true
        Task.detached(priority: .userInitiated) {
            do {
                let out = try LocalGitService.push(at: dir, authToken: token)
                await MainActor.run {
                    self.isLoading = false
                    self.statusMessage = out.isEmpty ? "Pushed to remote." : out
                    self.refreshLocalGit()
                }
                await self.refreshSelectedRepoRemoteDetails()
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func runLocalPull() {
        guard let dir = localRepoURL else { return }
        let token = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount)
        isLoading = true
        Task.detached(priority: .userInitiated) {
            do {
                let out = try LocalGitService.pull(at: dir, authToken: token)
                await MainActor.run {
                    self.isLoading = false
                    self.statusMessage = out.isEmpty ? "Pulled latest changes." : out
                    self.refreshLocalGit()
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                    self.refreshLocalGit()
                }
            }
        }
    }

    public func checkoutLocalBranch(create: Bool) {
        guard let dir = localRepoURL else { return }
        let name = localBranchInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            try LocalGitService.checkout(branch: name, create: create, at: dir)
            localBranchInput = ""
            statusMessage = "Switched to branch \(name)"
            refreshLocalGit()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openConflictResolver(for path: String) {
        guard let dir = localRepoURL else { return }
        do {
            activeConflictFile = try LocalGitService.loadConflictFile(relativePath: path, at: dir)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func resolveConflict(choice: ConflictResolutionChoice) {
        guard let dir = localRepoURL, let file = activeConflictFile else { return }
        do {
            try LocalGitService.resolveConflictFile(relativePath: file.path, choice: choice, at: dir)
            activeConflictFile = nil
            statusMessage = "Resolved and staged \(file.path)"
            refreshLocalGit()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func runTerminalGitCommand(_ rawInput: String? = nil) {
        guard let dir = localRepoURL else {
            errorMessage = "Clone or select a local repository folder first."
            return
        }
        let raw = (rawInput ?? terminalCommandInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        var parts = raw.split(separator: " ").map(String.init)
        if parts.first == "git" {
            parts.removeFirst()
        }
        guard !parts.isEmpty else { return }

        let token = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.oauthTokenAccount)
        let needsToken = ["push", "pull", "fetch", "clone"].contains(parts[0])
        Task.detached(priority: .userInitiated) {
            do {
                let res = try LocalGitService.runGitRaw(arguments: parts, in: dir, authToken: needsToken ? token : nil)
                let combined = [res.stdout, res.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
                await MainActor.run {
                    self.terminalOutputLog += "\n$ git \(parts.joined(separator: " "))\n\(combined.isEmpty ? "(exit \(res.exitCode))" : combined)\n"
                    self.refreshLocalGit()
                }
            } catch {
                await MainActor.run {
                    self.terminalOutputLog += "\n$ git \(parts.joined(separator: " "))\nError: \(error.localizedDescription)\n"
                }
            }
        }
    }

    // MARK: - PRs, Issues & Discussions

    public func inspectPullRequest(_ pr: GitHubPullRequest) {
        selectedPR = pr
        prAIReviewSummary = ""
        prAIFindings = []
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let files = try await api.fetchPullRequestFiles(owner: repo.owner.login, repo: repo.name, number: pr.number)
                self.prFiles = files
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func runAIReviewOnSelectedPR() {
        Task {
            let res = await GitHubAIAssistant.reviewPullRequestFiles(prFiles)
            prAIReviewSummary = res.summary
            prAIFindings = res.findings
            if prReviewBody.isEmpty {
                prReviewBody = res.summary
            }
        }
    }

    public func submitPRReview(event: String) {
        guard let repo = selectedRepo, let pr = selectedPR else { return }
        Task {
            do {
                try await api.submitPullRequestReview(
                    owner: repo.owner.login,
                    repo: repo.name,
                    number: pr.number,
                    event: event,
                    body: prReviewBody.isEmpty ? "Reviewed via OneMac" : prReviewBody
                )
                statusMessage = "Submitted \(event) review on PR #\(pr.number)"
                prReviewBody = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func mergeSelectedPR() {
        guard let repo = selectedRepo, let pr = selectedPR else { return }
        Task {
            do {
                try await api.mergePullRequest(owner: repo.owner.login, repo: repo.name, number: pr.number)
                selectedPR = nil
                statusMessage = "Merged PR #\(pr.number)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func createPullRequest() {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let created = try await api.createPullRequest(
                    owner: repo.owner.login,
                    repo: repo.name,
                    title: newPRTitle,
                    body: newPRBody,
                    head: newPRHead,
                    base: newPRBase.isEmpty ? repo.defaultBranch : newPRBase
                )
                showCreatePRSheet = false
                newPRTitle = ""
                newPRBody = ""
                statusMessage = "Created PR #\(created.number)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func createIssue() {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let created = try await api.createIssue(owner: repo.owner.login, repo: repo.name, title: newIssueTitle, body: newIssueBody)
                showCreateIssueSheet = false
                newIssueTitle = ""
                newIssueBody = ""
                statusMessage = "Created Issue #\(created.number)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func toggleIssueState(_ issue: GitHubIssue) {
        guard let repo = selectedRepo else { return }
        let next = issue.state == "open" ? "closed" : "open"
        Task {
            do {
                try await api.updateIssueState(owner: repo.owner.login, repo: repo.name, number: issue.number, state: next)
                statusMessage = "Marked Issue #\(issue.number) as \(next)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func postIssueComment() {
        guard let repo = selectedRepo, let issue = issueCommentTarget else { return }
        let text = issueCommentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            do {
                try await api.postComment(owner: repo.owner.login, repo: repo.name, issueNumber: issue.number, body: text)
                issueCommentTarget = nil
                issueCommentDraft = ""
                statusMessage = "Posted comment on #\(issue.number)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func postDiscussionComment() {
        guard let disc = discussionCommentTarget else { return }
        let text = discussionCommentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            do {
                try await api.addDiscussionComment(discussionId: disc.id, body: text)
                discussionCommentTarget = nil
                discussionCommentDraft = ""
                statusMessage = "Replied to discussion #\(disc.number)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Actions & Releases

    public func dispatchWorkflow(_ workflow: GitHubWorkflow) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                try await api.dispatchWorkflow(owner: repo.owner.login, repo: repo.name, workflowId: workflow.id, ref: selectedBranch)
                statusMessage = "Dispatched \(workflow.name) on \(selectedBranch)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func rerunWorkflow(_ run: GitHubWorkflowRun) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                try await api.rerunWorkflowRun(owner: repo.owner.login, repo: repo.name, runId: run.id)
                statusMessage = "Re-running workflow #\(run.runNumber)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func cancelWorkflow(_ run: GitHubWorkflowRun) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                try await api.cancelWorkflowRun(owner: repo.owner.login, repo: repo.name, runId: run.id)
                statusMessage = "Cancelled workflow #\(run.runNumber)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func viewWorkflowLogs(_ run: GitHubWorkflowRun) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let jobs = try await api.fetchWorkflowJobs(owner: repo.owner.login, repo: repo.name, runId: run.id)
                selectedRunJobs = jobs
                if let first = jobs.first {
                    workflowJobLogText = (try? await api.fetchWorkflowJobLog(owner: repo.owner.login, repo: repo.name, jobId: first.id)) ?? "(No logs available)"
                } else {
                    workflowJobLogText = "No jobs recorded for this run."
                }
                showWorkflowLogSheet = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func loadJobLog(_ job: GitHubWorkflowJob) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                workflowJobLogText = try await api.fetchWorkflowJobLog(owner: repo.owner.login, repo: repo.name, jobId: job.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func createRelease() {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                let rel = try await api.createRelease(
                    owner: repo.owner.login,
                    repo: repo.name,
                    tagName: newReleaseTag,
                    name: newReleaseName.isEmpty ? newReleaseTag : newReleaseName,
                    body: newReleaseBody,
                    targetCommitish: selectedBranch,
                    prerelease: newReleasePrerelease
                )
                showCreateReleaseSheet = false
                newReleaseTag = ""
                newReleaseName = ""
                newReleaseBody = ""
                statusMessage = "Published release \(rel.tagName)"
                await refreshSelectedRepoRemoteDetails()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Search & Notifications

    public func executeGlobalSearch() {
        let q = globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isLoading = true
        Task {
            do {
                if globalSearchIsCode {
                    globalCodeResults = try await api.searchCode(query: q)
                } else {
                    globalRepoResults = try await api.searchRepositories(query: q)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    public func markNotificationRead(_ item: GitHubNotification) {
        Task {
            do {
                try await api.markNotificationRead(threadId: item.id)
                notifications.removeAll { $0.id == item.id }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - SSH Keys, Secrets & AI Key

    public func refreshSSHKeys() {
        localSSHKeys = LocalGitService.listLocalSSHKeys()
        Task {
            do {
                githubSSHKeys = try await api.fetchSSHKeys()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func generateLocalSSHKey() {
        let email = currentUser?.login ?? "onemac"
        do {
            let key = try LocalGitService.generateLocalEd25519Key(name: generateSSHKeyName, comment: "\(email)@onemac")
            localSSHKeys = LocalGitService.listLocalSSHKeys()
            newSSHTitle = "OneMac (\(key.name))"
            newSSHKeyText = key.publicKeyContent
            statusMessage = "Generated \(key.publicKeyPath)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func uploadSSHKeyToGitHub() {
        guard !newSSHTitle.isEmpty, !newSSHKeyText.isEmpty else { return }
        Task {
            do {
                _ = try await api.addSSHKey(title: newSSHTitle, publicKey: newSSHKeyText)
                newSSHTitle = ""
                newSSHKeyText = ""
                statusMessage = "Uploaded SSH key to GitHub."
                refreshSSHKeys()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func deleteGitHubSSHKey(_ key: GitHubSSHKey) {
        Task {
            do {
                try await api.deleteSSHKey(id: key.id)
                githubSSHKeys.removeAll { $0.id == key.id }
                statusMessage = "Removed SSH key \(key.title)"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func saveRepoSecret() {
        guard let repo = selectedRepo else { return }
        let name = newSecretName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !name.isEmpty, !newSecretValue.isEmpty else { return }
        let val = newSecretValue
        newSecretValue = ""
        Task {
            do {
                try await api.setRepoSecret(owner: repo.owner.login, repo: repo.name, name: name, plaintextValue: val)
                newSecretName = ""
                statusMessage = "Encrypted and saved secret \(name)"
                repoSecrets = try await api.fetchRepoSecrets(owner: repo.owner.login, repo: repo.name)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func deleteRepoSecret(_ secret: GitHubSecretItem) {
        guard let repo = selectedRepo else { return }
        Task {
            do {
                try await api.deleteRepoSecret(owner: repo.owner.login, repo: repo.name, name: secret.name)
                repoSecrets.removeAll { $0.name == secret.name }
                statusMessage = "Deleted secret \(secret.name)"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func saveAIKey() {
        let trimmed = aiApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        aiApiKeyInput = ""
        do {
            try GitHubKeychainStore.saveSecret(trimmed, account: GitHubKeychainStore.aiApiKeyAccount)
            hasStoredAiKey = true
            statusMessage = "Saved AI API key securely in macOS Keychain."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func removeAIKey() {
        GitHubKeychainStore.deleteSecret(account: GitHubKeychainStore.aiApiKeyAccount)
        hasStoredAiKey = false
        statusMessage = "Removed AI API key from Keychain."
    }
}
