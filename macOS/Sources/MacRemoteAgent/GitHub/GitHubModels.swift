import Foundation

public enum GitHubSection: Int, CaseIterable, Identifiable, Sendable {
    case repositories = 0
    case workspace = 1
    case pullRequestsAndIssues = 2
    case actionsAndReleases = 3
    case searchAndActivity = 4
    case securityAndSettings = 5

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .repositories: return "Repositories"
        case .workspace: return "Git & Files"
        case .pullRequestsAndIssues: return "PRs, Issues & Discuss"
        case .actionsAndReleases: return "Actions & Releases"
        case .searchAndActivity: return "Search & Activity"
        case .securityAndSettings: return "Keys & Settings"
        }
    }

    public var iconName: String {
        switch self {
        case .repositories: return "books.vertical"
        case .workspace: return "arrow.triangle.branch"
        case .pullRequestsAndIssues: return "arrow.triangle.pull"
        case .actionsAndReleases: return "play.circle"
        case .searchAndActivity: return "magnifyingglass"
        case .securityAndSettings: return "key.horizontal"
        }
    }
}

public struct GitHubRateLimit: Sendable {
    public let limit: Int
    public let remaining: Int
    public let resetAt: Date?
}

public struct GitHubUser: Codable, Sendable, Identifiable {
    public let id: Int
    public let login: String
    public let name: String?
    public let avatarUrl: String
    public let htmlUrl: String
    public let bio: String?
    public let publicRepos: Int?
    public let totalPrivateRepos: Int?
    public let followers: Int?
    public let following: Int?

    enum CodingKeys: String, CodingKey {
        case id, login, name, bio, followers, following
        case avatarUrl = "avatar_url"
        case htmlUrl = "html_url"
        case publicRepos = "public_repos"
        case totalPrivateRepos = "total_private_repos"
    }

    public init(
        id: Int,
        login: String,
        name: String? = nil,
        avatarUrl: String = "",
        htmlUrl: String = "",
        bio: String? = nil,
        publicRepos: Int? = nil,
        totalPrivateRepos: Int? = nil,
        followers: Int? = nil,
        following: Int? = nil
    ) {
        self.id = id
        self.login = login
        self.name = name
        self.avatarUrl = avatarUrl
        self.htmlUrl = htmlUrl
        self.bio = bio
        self.publicRepos = publicRepos
        self.totalPrivateRepos = totalPrivateRepos
        self.followers = followers
        self.following = following
    }
}

public struct GitHubOrg: Codable, Sendable, Identifiable {
    public let id: Int
    public let login: String
    public let avatarUrl: String?
    public let description: String?

    enum CodingKeys: String, CodingKey {
        case id, login, description
        case avatarUrl = "avatar_url"
    }
}

public struct GitHubRepoOwner: Codable, Sendable {
    public let login: String
    public let avatarUrl: String?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarUrl = "avatar_url"
    }
}

public struct GitHubRepoPermissions: Codable, Sendable {
    public let admin: Bool?
    public let maintain: Bool?
    public let push: Bool?
    public let pull: Bool?
}

public struct GitHubRepo: Codable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let fullName: String
    public let owner: GitHubRepoOwner
    public let isPrivate: Bool
    public let description: String?
    public let htmlUrl: String
    public let cloneUrl: String
    public let sshUrl: String
    public let defaultBranch: String
    public let stargazersCount: Int
    public let forksCount: Int
    public let watchersCount: Int
    public let openIssuesCount: Int
    public let language: String?
    public let updatedAt: String
    public let archived: Bool?
    public let topics: [String]?
    public let permissions: GitHubRepoPermissions?

    enum CodingKeys: String, CodingKey {
        case id, name, owner, description, language, archived, topics, permissions
        case fullName = "full_name"
        case isPrivate = "private"
        case htmlUrl = "html_url"
        case cloneUrl = "clone_url"
        case sshUrl = "ssh_url"
        case defaultBranch = "default_branch"
        case stargazersCount = "stargazers_count"
        case forksCount = "forks_count"
        case watchersCount = "watchers_count"
        case openIssuesCount = "open_issues_count"
        case updatedAt = "updated_at"
    }
}

public struct GitHubBranchCommitRef: Codable, Sendable {
    public let sha: String
}

public struct GitHubBranch: Codable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let commit: GitHubBranchCommitRef
    public let isProtected: Bool?

    enum CodingKeys: String, CodingKey {
        case name, commit
        case isProtected = "protected"
    }
}

public struct GitHubCommitAuthor: Codable, Sendable {
    public let name: String?
    public let email: String?
    public let date: String?
}

public struct GitHubCommitDetail: Codable, Sendable {
    public let message: String
    public let author: GitHubCommitAuthor?
}

public struct GitHubCommitParent: Codable, Sendable {
    public let sha: String
}

public struct GitHubCommit: Codable, Sendable, Identifiable {
    public var id: String { sha }
    public let sha: String
    public let commit: GitHubCommitDetail
    public let author: GitHubRepoOwner?
    public let parents: [GitHubCommitParent]?
    public let htmlUrl: String?

    enum CodingKeys: String, CodingKey {
        case sha, commit, author, parents
        case htmlUrl = "html_url"
    }
}

public struct GitHubContributor: Codable, Sendable, Identifiable {
    public let id: Int
    public let login: String
    public let avatarUrl: String?
    public let contributions: Int

    enum CodingKeys: String, CodingKey {
        case id, login, contributions
        case avatarUrl = "avatar_url"
    }
}

public struct GitHubContentItem: Codable, Sendable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let sha: String
    public let size: Int
    public let type: String // "file" or "dir"
    public let content: String?
    public let encoding: String?
    public let htmlUrl: String?

    enum CodingKeys: String, CodingKey {
        case name, path, sha, size, type, content, encoding
        case htmlUrl = "html_url"
    }

    public var isDirectory: Bool { type == "dir" }

    public var decodedTextContent: String? {
        guard let content, encoding == "base64" else { return nil }
        let cleaned = content.replacingOccurrences(of: "\n", with: "")
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

public struct GitHubPRBranchRef: Codable, Sendable {
    public let ref: String
    public let sha: String
}

public struct GitHubPullRequest: Codable, Sendable, Identifiable {
    public let id: Int
    public let number: Int
    public let title: String
    public let body: String?
    public let state: String
    public let user: GitHubRepoOwner
    public let head: GitHubPRBranchRef
    public let base: GitHubPRBranchRef
    public let htmlUrl: String
    public let createdAt: String
    public let draft: Bool?
    public let mergeable: Bool?

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, user, head, base, draft, mergeable
        case htmlUrl = "html_url"
        case createdAt = "created_at"
    }
}

public struct GitHubPRFile: Codable, Sendable, Identifiable {
    public var id: String { filename }
    public let filename: String
    public let status: String
    public let additions: Int
    public let deletions: Int
    public let changes: Int
    public let patch: String?
}

public struct GitHubLabel: Codable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let color: String?
}

public struct GitHubIssue: Codable, Sendable, Identifiable {
    public let id: Int
    public let number: Int
    public let title: String
    public let body: String?
    public let state: String
    public let user: GitHubRepoOwner
    public let htmlUrl: String
    public let createdAt: String
    public let comments: Int
    public let labels: [GitHubLabel]?
    public let pullRequest: GitHubBranchCommitRef?

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, user, comments, labels
        case htmlUrl = "html_url"
        case createdAt = "created_at"
        case pullRequest = "pull_request"
    }

    public var isPullRequest: Bool { pullRequest != nil }
}

public struct GitHubDiscussion: Identifiable, Sendable {
    public let id: String
    public let number: Int
    public let title: String
    public let bodyText: String
    public let authorLogin: String
    public let categoryName: String
    public let url: String
    public let createdAt: String
    public let commentCount: Int
}

public struct GitHubWorkflow: Codable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let path: String
    public let state: String
}

public struct GitHubWorkflowRun: Codable, Sendable, Identifiable {
    public let id: Int
    public let name: String?
    public let displayTitle: String?
    public let status: String?
    public let conclusion: String?
    public let headBranch: String?
    public let headSha: String?
    public let event: String?
    public let runNumber: Int
    public let createdAt: String
    public let htmlUrl: String

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, event
        case displayTitle = "display_title"
        case headBranch = "head_branch"
        case headSha = "head_sha"
        case runNumber = "run_number"
        case createdAt = "created_at"
        case htmlUrl = "html_url"
    }
}

public struct GitHubWorkflowJob: Codable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let status: String
    public let conclusion: String?
}

public struct GitHubRelease: Codable, Sendable, Identifiable {
    public let id: Int
    public let tagName: String
    public let name: String?
    public let body: String?
    public let draft: Bool
    public let prerelease: Bool
    public let createdAt: String
    public let htmlUrl: String

    enum CodingKeys: String, CodingKey {
        case id, name, body, draft, prerelease
        case tagName = "tag_name"
        case createdAt = "created_at"
        case htmlUrl = "html_url"
    }
}

public struct GitHubTag: Codable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let commit: GitHubBranchCommitRef
}

public struct GitHubDeployment: Codable, Sendable, Identifiable {
    public let id: Int
    public let environment: String
    public let ref: String
    public let description: String?
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, environment, ref, description
        case createdAt = "created_at"
    }
}

public struct GitHubNotificationSubject: Codable, Sendable {
    public let title: String
    public let type: String
    public let url: String?
}

public struct GitHubNotificationRepo: Codable, Sendable {
    public let fullName: String
    enum CodingKeys: String, CodingKey {
        case fullName = "full_name"
    }
}

public struct GitHubNotification: Codable, Sendable, Identifiable {
    public let id: String
    public let unread: Bool
    public let reason: String
    public let updatedAt: String
    public let subject: GitHubNotificationSubject
    public let repository: GitHubNotificationRepo

    enum CodingKeys: String, CodingKey {
        case id, unread, reason, subject, repository
        case updatedAt = "updated_at"
    }
}

public struct GitHubEventRepo: Codable, Sendable {
    public let name: String
}

public struct GitHubEvent: Codable, Sendable, Identifiable {
    public let id: String
    public let type: String
    public let repo: GitHubEventRepo
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, type, repo
        case createdAt = "created_at"
    }
}

public struct GitHubSSHKey: Codable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let key: String
    public let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title, key
        case createdAt = "created_at"
    }
}

public struct LocalSSHKey: Identifiable, Sendable {
    public var id: String { publicKeyPath }
    public let name: String
    public let publicKeyPath: String
    public let publicKeyContent: String
    public let fingerprint: String
}

public struct GitHubSecretItem: Codable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let createdAt: String
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case name
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct GitHubRepoPublicKey: Codable, Sendable {
    public let keyId: String
    public let key: String

    enum CodingKeys: String, CodingKey {
        case keyId = "key_id"
        case key
    }
}

public struct GitHubCodeSearchItem: Codable, Sendable, Identifiable {
    public var id: String { "\(repository.fullName)/\(path)" }
    public let name: String
    public let path: String
    public let htmlUrl: String
    public let repository: GitHubRepo

    enum CodingKeys: String, CodingKey {
        case name, path, repository
        case htmlUrl = "html_url"
    }
}

// MARK: - Local Git & Visual Graph Models

public struct LocalGitFileChange: Identifiable, Sendable, Equatable {
    public var id: String { "\(statusCode)-\(path)" }
    public let path: String
    public let statusCode: String
    public let isStaged: Bool
    public let isConflicted: Bool
    public let isUntracked: Bool

    public init(path: String, statusCode: String, isStaged: Bool, isConflicted: Bool, isUntracked: Bool) {
        self.path = path
        self.statusCode = statusCode
        self.isStaged = isStaged
        self.isConflicted = isConflicted
        self.isUntracked = isUntracked
    }
}

public struct LocalGitStatus: Sendable {
    public let repoPath: String
    public let currentBranch: String
    public let ahead: Int
    public let behind: Int
    public let changes: [LocalGitFileChange]
}

public struct GitConflictHunk: Identifiable, Sendable {
    public let id: Int
    public let oursLabel: String
    public let oursContent: String
    public let theirsLabel: String
    public let theirsContent: String
}

public struct GitConflictFile: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let rawContent: String
    public let hunks: [GitConflictHunk]
}

public struct GitGraphNode: Identifiable, Sendable {
    public var id: String { sha }
    public let sha: String
    public let shortSha: String
    public let message: String
    public let authorName: String
    public let dateText: String
    public let refs: [String]
    public let parents: [String]
    public let lane: Int
    public let activeLanesCount: Int
}

public struct GitHubSavedAccount: Codable, Identifiable, Sendable, Equatable {
    public var id: String { login.lowercased() }
    public let login: String
    public let name: String?
    public let avatarUrl: String
    public let addedAt: Date

    public init(login: String, name: String?, avatarUrl: String, addedAt: Date = Date()) {
        self.login = login
        self.name = name
        self.avatarUrl = avatarUrl
        self.addedAt = addedAt
    }
}
