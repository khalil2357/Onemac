import Foundation

public enum GitHubAPIError: Error, LocalizedError {
    case unauthorized
    case rateLimited(Date?)
    case conflict(String)
    case httpError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "GitHub authentication failed or token lacks required scope."
        case .rateLimited(let reset):
            if let reset {
                return "GitHub API rate limit exceeded. Resets at \(reset.formatted(date: .omitted, time: .shortened))."
            }
            return "GitHub API rate limit exceeded."
        case .conflict(let msg):
            return "Conflict: \(msg)"
        case .httpError(let code, let msg):
            return "GitHub API (\(code)): \(msg)"
        case .invalidResponse:
            return "Invalid response from GitHub API."
        }
    }
}

private struct GitHubErrorBody: Codable {
    let message: String?
}

private struct GitHubRepoSearchWrapper: Codable {
    let items: [GitHubRepo]
}

private struct GitHubCodeSearchWrapper: Codable {
    let items: [GitHubCodeSearchItem]
}

private struct GitHubBranchesWrapper {
    let branches: [GitHubBranch]
}

private struct GitHubWorkflowsWrapper: Codable {
    let workflows: [GitHubWorkflow]
}

private struct GitHubRunsWrapper: Codable {
    let workflowRuns: [GitHubWorkflowRun]
    enum CodingKeys: String, CodingKey {
        case workflowRuns = "workflow_runs"
    }
}

private struct GitHubJobsWrapper: Codable {
    let jobs: [GitHubWorkflowJob]
}

private struct GitHubSecretsWrapper: Codable {
    let secrets: [GitHubSecretItem]
}

private struct GitHubContentWriteResponse: Codable {
    let content: GitHubContentItem?
}

public actor GitHubAPIClient {
    private let baseURL = "https://api.github.com"
    private let session: URLSession
    private var token: String = ""
    public private(set) var latestRateLimit: GitHubRateLimit?

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func setToken(_ newToken: String) {
        self.token = newToken
    }

    public func hasToken() -> Bool {
        !token.isEmpty
    }

    // MARK: - Core HTTP

    private func request(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        jsonBody: [String: Any]? = nil,
        accept: String = "application/vnd.github+json"
    ) async throws -> (Data, HTTPURLResponse) {
        guard !token.isEmpty else { throw GitHubAPIError.unauthorized }

        var components = URLComponents(string: path.hasPrefix("http") ? path : "\(baseURL)\(path)")!
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else { throw GitHubAPIError.invalidResponse }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("OneMac-macOS", forHTTPHeaderField: "User-Agent")
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubAPIError.invalidResponse
        }

        updateRateLimit(from: http)

        switch http.statusCode {
        case 200...299:
            return (data, http)
        case 401:
            throw GitHubAPIError.unauthorized
        case 403, 429:
            let msg = (try? JSONDecoder().decode(GitHubErrorBody.self, from: data))?.message ?? "Forbidden"
            if msg.lowercased().contains("rate limit") {
                throw GitHubAPIError.rateLimited(latestRateLimit?.resetAt)
            }
            throw GitHubAPIError.httpError(http.statusCode, msg)
        case 409:
            let msg = (try? JSONDecoder().decode(GitHubErrorBody.self, from: data))?.message ?? "Merge conflict"
            throw GitHubAPIError.conflict(msg)
        default:
            let msg = (try? JSONDecoder().decode(GitHubErrorBody.self, from: data))?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw GitHubAPIError.httpError(http.statusCode, msg)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, path: String, queryItems: [URLQueryItem] = []) async throws -> T {
        let (data, _) = try await request(path: path, queryItems: queryItems)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func updateRateLimit(from http: HTTPURLResponse) {
        let headers = http.allHeaderFields
        let limit = (headers["X-RateLimit-Limit"] as? String).flatMap(Int.init)
            ?? (headers["x-ratelimit-limit"] as? String).flatMap(Int.init)
        let remaining = (headers["X-RateLimit-Remaining"] as? String).flatMap(Int.init)
            ?? (headers["x-ratelimit-remaining"] as? String).flatMap(Int.init)
        let resetTs = (headers["X-RateLimit-Reset"] as? String).flatMap(TimeInterval.init)
            ?? (headers["x-ratelimit-reset"] as? String).flatMap(TimeInterval.init)
        if let limit, let remaining {
            latestRateLimit = GitHubRateLimit(
                limit: limit,
                remaining: remaining,
                resetAt: resetTs.map { Date(timeIntervalSince1970: $0) }
            )
        }
    }

    // MARK: - User, Orgs & Activity

    public func fetchAuthenticatedUser() async throws -> GitHubUser {
        try await decode(GitHubUser.self, path: "/user")
    }

    public func fetchOrganizations() async throws -> [GitHubOrg] {
        try await decode([GitHubOrg].self, path: "/user/orgs", queryItems: [URLQueryItem(name: "per_page", value: "50")])
    }

    public func fetchUserEvents(login: String) async throws -> [GitHubEvent] {
        try await decode([GitHubEvent].self, path: "/users/\(login)/events", queryItems: [URLQueryItem(name: "per_page", value: "30")])
    }

    public func fetchNotifications(all: Bool = false) async throws -> [GitHubNotification] {
        try await decode([GitHubNotification].self, path: "/notifications", queryItems: [
            URLQueryItem(name: "all", value: all ? "true" : "false"),
            URLQueryItem(name: "per_page", value: "30")
        ])
    }

    public func markNotificationRead(threadId: String) async throws {
        _ = try await request(path: "/notifications/threads/\(threadId)", method: "PATCH")
    }

    // MARK: - Repositories

    public func fetchUserRepositories(org: String? = nil) async throws -> [GitHubRepo] {
        if let org, !org.isEmpty {
            return try await decode([GitHubRepo].self, path: "/orgs/\(org)/repos", queryItems: [
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "per_page", value: "100")
            ])
        }
        return try await decode([GitHubRepo].self, path: "/user/repos", queryItems: [
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member")
        ])
    }

    public func createRepository(name: String, description: String, isPrivate: Bool, autoInit: Bool, org: String? = nil) async throws -> GitHubRepo {
        let path = (org?.isEmpty == false) ? "/orgs/\(org!)/repos" : "/user/repos"
        let (data, _) = try await request(path: path, method: "POST", jsonBody: [
            "name": name,
            "description": description,
            "private": isPrivate,
            "auto_init": autoInit
        ])
        return try JSONDecoder().decode(GitHubRepo.self, from: data)
    }

    public func updateRepository(owner: String, repo: String, description: String?, isPrivate: Bool?, defaultBranch: String?, archived: Bool?) async throws -> GitHubRepo {
        var body: [String: Any] = [:]
        if let description { body["description"] = description }
        if let isPrivate { body["private"] = isPrivate }
        if let defaultBranch, !defaultBranch.isEmpty { body["default_branch"] = defaultBranch }
        if let archived { body["archived"] = archived }
        let (data, _) = try await request(path: "/repos/\(owner)/\(repo)", method: "PATCH", jsonBody: body)
        return try JSONDecoder().decode(GitHubRepo.self, from: data)
    }

    public func deleteRepository(owner: String, repo: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)", method: "DELETE")
    }

    public func fetchLanguages(owner: String, repo: String) async throws -> [String: Int] {
        try await decode([String: Int].self, path: "/repos/\(owner)/\(repo)/languages")
    }

    public func fetchContributors(owner: String, repo: String) async throws -> [GitHubContributor] {
        try await decode([GitHubContributor].self, path: "/repos/\(owner)/\(repo)/contributors", queryItems: [URLQueryItem(name: "per_page", value: "25")])
    }

    // MARK: - Branches & Commits

    public func fetchBranches(owner: String, repo: String) async throws -> [GitHubBranch] {
        try await decode([GitHubBranch].self, path: "/repos/\(owner)/\(repo)/branches", queryItems: [URLQueryItem(name: "per_page", value: "100")])
    }

    public func createBranch(owner: String, repo: String, name: String, fromSha: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/git/refs", method: "POST", jsonBody: [
            "ref": "refs/heads/\(name)",
            "sha": fromSha
        ])
    }

    public func deleteBranch(owner: String, repo: String, name: String) async throws {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        _ = try await request(path: "/repos/\(owner)/\(repo)/git/refs/heads/\(encoded)", method: "DELETE")
    }

    public func mergeBranches(owner: String, repo: String, base: String, head: String, commitMessage: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/merges", method: "POST", jsonBody: [
            "base": base,
            "head": head,
            "commit_message": commitMessage
        ])
    }

    public func fetchCommits(owner: String, repo: String, branch: String) async throws -> [GitHubCommit] {
        try await decode([GitHubCommit].self, path: "/repos/\(owner)/\(repo)/commits", queryItems: [
            URLQueryItem(name: "sha", value: branch),
            URLQueryItem(name: "per_page", value: "40")
        ])
    }

    // MARK: - Files (Contents API)

    public func fetchDirectoryContents(owner: String, repo: String, path: String, ref: String) async throws -> [GitHubContentItem] {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpoint = clean.isEmpty ? "/repos/\(owner)/\(repo)/contents" : "/repos/\(owner)/\(repo)/contents/\(clean)"
        let (data, _) = try await request(path: endpoint, queryItems: [URLQueryItem(name: "ref", value: ref)])
        if let items = try? JSONDecoder().decode([GitHubContentItem].self, from: data) {
            return items.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory && !rhs.isDirectory }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
        let single = try JSONDecoder().decode(GitHubContentItem.self, from: data)
        return [single]
    }

    public func fetchFileContent(owner: String, repo: String, path: String, ref: String) async throws -> GitHubContentItem {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return try await decode(GitHubContentItem.self, path: "/repos/\(owner)/\(repo)/contents/\(clean)", queryItems: [
            URLQueryItem(name: "ref", value: ref)
        ])
    }

    public func upsertFile(owner: String, repo: String, path: String, branch: String, message: String, contentText: String, sha: String?) async throws {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var body: [String: Any] = [
            "message": message,
            "content": Data(contentText.utf8).base64EncodedString(),
            "branch": branch
        ]
        if let sha, !sha.isEmpty {
            body["sha"] = sha
        }
        _ = try await request(path: "/repos/\(owner)/\(repo)/contents/\(clean)", method: "PUT", jsonBody: body)
    }

    public func deleteFile(owner: String, repo: String, path: String, branch: String, message: String, sha: String) async throws {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        _ = try await request(path: "/repos/\(owner)/\(repo)/contents/\(clean)", method: "DELETE", jsonBody: [
            "message": message,
            "sha": sha,
            "branch": branch
        ])
    }

    // MARK: - Pull Requests, Issues, Reviews & Discussions

    public func fetchPullRequests(owner: String, repo: String) async throws -> [GitHubPullRequest] {
        try await decode([GitHubPullRequest].self, path: "/repos/\(owner)/\(repo)/pulls", queryItems: [
            URLQueryItem(name: "state", value: "all"),
            URLQueryItem(name: "per_page", value: "30")
        ])
    }

    public func createPullRequest(owner: String, repo: String, title: String, body: String, head: String, base: String) async throws -> GitHubPullRequest {
        let (data, _) = try await request(path: "/repos/\(owner)/\(repo)/pulls", method: "POST", jsonBody: [
            "title": title,
            "body": body,
            "head": head,
            "base": base
        ])
        return try JSONDecoder().decode(GitHubPullRequest.self, from: data)
    }

    public func mergePullRequest(owner: String, repo: String, number: Int, method: String = "merge") async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/pulls/\(number)/merge", method: "PUT", jsonBody: [
            "merge_method": method
        ])
    }

    public func fetchPullRequestFiles(owner: String, repo: String, number: Int) async throws -> [GitHubPRFile] {
        try await decode([GitHubPRFile].self, path: "/repos/\(owner)/\(repo)/pulls/\(number)/files", queryItems: [
            URLQueryItem(name: "per_page", value: "50")
        ])
    }

    public func submitPullRequestReview(owner: String, repo: String, number: Int, event: String, body: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/pulls/\(number)/reviews", method: "POST", jsonBody: [
            "event": event, // "APPROVE", "REQUEST_CHANGES", "COMMENT"
            "body": body
        ])
    }

    public func fetchIssues(owner: String, repo: String) async throws -> [GitHubIssue] {
        let items = try await decode([GitHubIssue].self, path: "/repos/\(owner)/\(repo)/issues", queryItems: [
            URLQueryItem(name: "state", value: "all"),
            URLQueryItem(name: "per_page", value: "40")
        ])
        return items.filter { !$0.isPullRequest }
    }

    public func createIssue(owner: String, repo: String, title: String, body: String) async throws -> GitHubIssue {
        let (data, _) = try await request(path: "/repos/\(owner)/\(repo)/issues", method: "POST", jsonBody: [
            "title": title,
            "body": body
        ])
        return try JSONDecoder().decode(GitHubIssue.self, from: data)
    }

    public func updateIssueState(owner: String, repo: String, number: Int, state: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/issues/\(number)", method: "PATCH", jsonBody: [
            "state": state
        ])
    }

    public func postComment(owner: String, repo: String, issueNumber: Int, body: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/issues/\(issueNumber)/comments", method: "POST", jsonBody: [
            "body": body
        ])
    }

    public func fetchDiscussions(owner: String, repo: String) async throws -> [GitHubDiscussion] {
        let query = """
        query($owner: String!, $repo: String!) {
          repository(owner: $owner, name: $repo) {
            discussions(first: 25, orderBy: {field: UPDATED_AT, direction: DESC}) {
              nodes {
                id
                number
                title
                bodyText
                url
                createdAt
                author { login }
                category { name }
                comments { totalCount }
              }
            }
          }
        }
        """
        let (data, _) = try await request(path: "/graphql", method: "POST", jsonBody: [
            "query": query,
            "variables": ["owner": owner, "repo": repo]
        ])
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = root["data"] as? [String: Any],
              let repoDict = dataDict["repository"] as? [String: Any],
              let discDict = repoDict["discussions"] as? [String: Any],
              let nodes = discDict["nodes"] as? [[String: Any]] else {
            return []
        }

        return nodes.compactMap { n in
            guard let id = n["id"] as? String,
                  let number = n["number"] as? Int,
                  let title = n["title"] as? String else { return nil }
            let bodyText = n["bodyText"] as? String ?? ""
            let url = n["url"] as? String ?? ""
            let createdAt = n["createdAt"] as? String ?? ""
            let author = (n["author"] as? [String: Any])?["login"] as? String ?? "ghost"
            let category = (n["category"] as? [String: Any])?["name"] as? String ?? "General"
            let count = (n["comments"] as? [String: Any])?["totalCount"] as? Int ?? 0
            return GitHubDiscussion(
                id: id,
                number: number,
                title: title,
                bodyText: bodyText,
                authorLogin: author,
                categoryName: category,
                url: url,
                createdAt: createdAt,
                commentCount: count
            )
        }
    }

    public func addDiscussionComment(discussionId: String, body: String) async throws {
        let mutation = """
        mutation($discussionId: ID!, $body: String!) {
          addDiscussionComment(input: {discussionId: $discussionId, body: $body}) {
            comment { id }
          }
        }
        """
        _ = try await request(path: "/graphql", method: "POST", jsonBody: [
            "query": mutation,
            "variables": ["discussionId": discussionId, "body": body]
        ])
    }

    // MARK: - Actions, Releases, Tags & Deployments

    public func fetchWorkflows(owner: String, repo: String) async throws -> [GitHubWorkflow] {
        let wrapper = try await decode(GitHubWorkflowsWrapper.self, path: "/repos/\(owner)/\(repo)/actions/workflows")
        return wrapper.workflows
    }

    public func fetchWorkflowRuns(owner: String, repo: String) async throws -> [GitHubWorkflowRun] {
        let wrapper = try await decode(GitHubRunsWrapper.self, path: "/repos/\(owner)/\(repo)/actions/runs", queryItems: [
            URLQueryItem(name: "per_page", value: "25")
        ])
        return wrapper.workflowRuns
    }

    public func dispatchWorkflow(owner: String, repo: String, workflowId: Int, ref: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/actions/workflows/\(workflowId)/dispatches", method: "POST", jsonBody: [
            "ref": ref
        ])
    }

    public func rerunWorkflowRun(owner: String, repo: String, runId: Int) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/actions/runs/\(runId)/rerun", method: "POST")
    }

    public func cancelWorkflowRun(owner: String, repo: String, runId: Int) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/actions/runs/\(runId)/cancel", method: "POST")
    }

    public func fetchWorkflowJobs(owner: String, repo: String, runId: Int) async throws -> [GitHubWorkflowJob] {
        let wrapper = try await decode(GitHubJobsWrapper.self, path: "/repos/\(owner)/\(repo)/actions/runs/\(runId)/jobs")
        return wrapper.jobs
    }

    public func fetchWorkflowJobLog(owner: String, repo: String, jobId: Int) async throws -> String {
        let (data, _) = try await request(path: "/repos/\(owner)/\(repo)/actions/jobs/\(jobId)/logs")
        return String(data: data, encoding: .utf8) ?? "(Binary log or empty)"
    }

    public func fetchReleases(owner: String, repo: String) async throws -> [GitHubRelease] {
        try await decode([GitHubRelease].self, path: "/repos/\(owner)/\(repo)/releases", queryItems: [URLQueryItem(name: "per_page", value: "25")])
    }

    public func createRelease(owner: String, repo: String, tagName: String, name: String, body: String, targetCommitish: String, prerelease: Bool) async throws -> GitHubRelease {
        let (data, _) = try await request(path: "/repos/\(owner)/\(repo)/releases", method: "POST", jsonBody: [
            "tag_name": tagName,
            "target_commitish": targetCommitish,
            "name": name,
            "body": body,
            "prerelease": prerelease
        ])
        return try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    public func deleteRelease(owner: String, repo: String, releaseId: Int) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/releases/\(releaseId)", method: "DELETE")
    }

    public func fetchTags(owner: String, repo: String) async throws -> [GitHubTag] {
        try await decode([GitHubTag].self, path: "/repos/\(owner)/\(repo)/tags", queryItems: [URLQueryItem(name: "per_page", value: "30")])
    }

    public func fetchDeployments(owner: String, repo: String) async throws -> [GitHubDeployment] {
        try await decode([GitHubDeployment].self, path: "/repos/\(owner)/\(repo)/deployments", queryItems: [URLQueryItem(name: "per_page", value: "25")])
    }

    // MARK: - Search

    public func searchRepositories(query: String) async throws -> [GitHubRepo] {
        let wrapper = try await decode(GitHubRepoSearchWrapper.self, path: "/search/repositories", queryItems: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "per_page", value: "30")
        ])
        return wrapper.items
    }

    public func searchCode(query: String) async throws -> [GitHubCodeSearchItem] {
        let wrapper = try await decode(GitHubCodeSearchWrapper.self, path: "/search/code", queryItems: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "per_page", value: "30")
        ])
        return wrapper.items
    }

    // MARK: - SSH Keys & Secrets

    public func fetchSSHKeys() async throws -> [GitHubSSHKey] {
        try await decode([GitHubSSHKey].self, path: "/user/keys")
    }

    public func addSSHKey(title: String, publicKey: String) async throws -> GitHubSSHKey {
        let (data, _) = try await request(path: "/user/keys", method: "POST", jsonBody: [
            "title": title,
            "key": publicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        ])
        return try JSONDecoder().decode(GitHubSSHKey.self, from: data)
    }

    public func deleteSSHKey(id: Int) async throws {
        _ = try await request(path: "/user/keys/\(id)", method: "DELETE")
    }

    public func fetchRepoSecrets(owner: String, repo: String) async throws -> [GitHubSecretItem] {
        let wrapper = try await decode(GitHubSecretsWrapper.self, path: "/repos/\(owner)/\(repo)/actions/secrets")
        return wrapper.secrets
    }

    public func setRepoSecret(owner: String, repo: String, name: String, plaintextValue: String) async throws {
        let pubKey = try await decode(GitHubRepoPublicKey.self, path: "/repos/\(owner)/\(repo)/actions/secrets/public-key")
        let encryptedBase64 = try SodiumSealedBox.sealBase64(plaintext: plaintextValue, recipientPublicKeyBase64: pubKey.key)
        _ = try await request(path: "/repos/\(owner)/\(repo)/actions/secrets/\(name)", method: "PUT", jsonBody: [
            "encrypted_value": encryptedBase64,
            "key_id": pubKey.keyId
        ])
    }

    public func deleteRepoSecret(owner: String, repo: String, name: String) async throws {
        _ = try await request(path: "/repos/\(owner)/\(repo)/actions/secrets/\(name)", method: "DELETE")
    }
}
