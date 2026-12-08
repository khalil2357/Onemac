import Foundation

public struct CommitSuggestion: Sendable {
    public let title: String
    public let body: String
    public let fullMessage: String
}

public struct CodeReviewFinding: Identifiable, Sendable {
    public let id = UUID()
    public let severity: String // "Warning", "Suggestion", "Security"
    public let file: String
    public let detail: String
}

public enum GitHubAIAssistant {

    /// Generates Conventional Commit suggestions from real `git diff` + changed file list.
    /// If the user stored an OpenAI API key in Keychain, enhances via OpenAI Chat Completions; otherwise uses local static diff analysis.
    public static func suggestCommitMessage(
        diffText: String,
        changedFiles: [LocalGitFileChange],
        branchName: String
    ) async -> CommitSuggestion {
        let fallback = buildDeterministicCommitSuggestion(diffText: diffText, changedFiles: changedFiles, branchName: branchName)
        guard let apiKey = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.aiApiKeyAccount),
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return fallback
        }

        let prompt = """
        Generate a concise Conventional Commit message (one subject line <= 72 chars, optional short bullet body) for these changed files and diff:
        Branch: \(branchName)
        Files: \(changedFiles.map { "\($0.statusCode) \($0.path)" }.prefix(20).joined(separator: ", "))
        Diff snippet:
        \(String(diffText.prefix(4000)))
        """

        if let aiText = try? await queryOpenAI(apiKey: apiKey, system: "You are a senior software engineer writing concise Git commit messages.", prompt: prompt) {
            let lines = aiText.split(whereSeparator: \.isNewline).map(String.init)
            let title = lines.first ?? fallback.title
            let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return CommitSuggestion(title: title, body: body, fullMessage: body.isEmpty ? title : "\(title)\n\n\(body)")
        }

        return fallback
    }

    public static func reviewPullRequestFiles(_ files: [GitHubPRFile]) async -> (summary: String, findings: [CodeReviewFinding]) {
        let localFindings = analyzePatchesLocally(files.map { ($0.filename, $0.patch ?? "") })
        let totalAdds = files.reduce(0) { $0 + $1.additions }
        let totalDels = files.reduce(0) { $0 + $1.deletions }

        var summary = "Reviewed \(files.count) changed file(s) (+\(totalAdds) / -\(totalDels) lines)."
        if localFindings.isEmpty {
            summary += " No obvious secrets, debug statements, or unsafe patterns detected in the diff."
        } else {
            summary += " Flagged \(localFindings.count) item(s) for review."
        }

        if let apiKey = GitHubKeychainStore.loadSecret(account: GitHubKeychainStore.aiApiKeyAccount),
           !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let patchSummary = files.prefix(12).map { "File: \($0.filename) (+\($0.additions)/-\($0.deletions))\n\(String(($0.patch ?? "").prefix(600)))" }.joined(separator: "\n---\n")
            if let aiReview = try? await queryOpenAI(
                apiKey: apiKey,
                system: "You are a thorough senior code reviewer. Provide concise, actionable feedback focusing on bugs, security, edge cases, and maintainability.",
                prompt: patchSummary
            ) {
                summary = aiReview
            }
        }

        return (summary, localFindings)
    }

    public static func buildDeterministicCommitSuggestion(
        diffText: String,
        changedFiles: [LocalGitFileChange],
        branchName: String
    ) -> CommitSuggestion {
        let lowerDiff = diffText.lowercased()
        let paths = changedFiles.map(\.path)

        let prefix: String
        if paths.allSatisfy({ $0.lowercased().hasSuffix(".md") || $0.lowercased().contains("docs/") }) && !paths.isEmpty {
            prefix = "docs"
        } else if paths.allSatisfy({ $0.lowercased().contains("test") }) && !paths.isEmpty {
            prefix = "test"
        } else if lowerDiff.contains("fix") || lowerDiff.contains("bug") || branchName.lowercased().contains("fix") {
            prefix = "fix"
        } else if changedFiles.contains(where: { $0.isUntracked || $0.statusCode.contains("A") }) {
            prefix = "feat"
        } else if changedFiles.contains(where: { $0.statusCode.contains("D") }) {
            prefix = "chore"
        } else {
            prefix = "refactor"
        }

        let scope = inferScope(from: paths)
        let primaryFiles = paths.prefix(3).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
        let extraCount = max(0, paths.count - 3)
        let suffix = extraCount > 0 ? " and \(extraCount) more" : ""
        let targetDesc = primaryFiles.isEmpty ? "working tree updates" : "\(primaryFiles)\(suffix)"
        let title = scope.isEmpty ? "\(prefix): update \(targetDesc)" : "\(prefix)(\(scope)): update \(targetDesc)"

        let bullets = changedFiles.prefix(8).map { "- [\($0.statusCode)] \($0.path)" }.joined(separator: "\n")
        let full = bullets.isEmpty ? title : "\(title)\n\n\(bullets)"
        return CommitSuggestion(title: title, body: bullets, fullMessage: full)
    }

    public static func analyzePatchesLocally(_ files: [(filename: String, patch: String)]) -> [CodeReviewFinding] {
        var findings: [CodeReviewFinding] = []
        let secretMarkers = ["api_key", "apikey", "secret_key", "private_key", "ghp_", "github_pat_", "sk-"]

        for (file, patch) in files {
            let addedLines = patch
                .split(whereSeparator: \.isNewline)
                .filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }
                .map { String($0.dropFirst()) }

            for line in addedLines {
                let lower = line.lowercased()
                if secretMarkers.contains(where: { lower.contains($0) }) && line.contains("=") {
                    findings.append(CodeReviewFinding(severity: "Security", file: file, detail: "Possible secret/credential assignment in added line: \(line.trimmingCharacters(in: .whitespaces).prefix(80))"))
                } else if lower.contains("print(") || lower.contains("console.log(") || lower.contains("nslog(") {
                    findings.append(CodeReviewFinding(severity: "Suggestion", file: file, detail: "Debug logging added: \(line.trimmingCharacters(in: .whitespaces).prefix(80))"))
                } else if lower.contains("todo") || lower.contains("fixme") {
                    findings.append(CodeReviewFinding(severity: "Warning", file: file, detail: "Unresolved TODO/FIXME marker introduced."))
                }
            }

            if addedLines.count > 250 {
                findings.append(CodeReviewFinding(severity: "Suggestion", file: file, detail: "Large diff (+\(addedLines.count) lines); consider splitting into smaller focused changes."))
            }
        }
        return findings
    }

    private static func inferScope(from paths: [String]) -> String {
        guard let first = paths.first else { return "" }
        let comps = first.split(separator: "/").map(String.init)
        if comps.count >= 2 {
            return comps[0].lowercased()
        }
        return ""
    }

    private static func queryOpenAI(apiKey: String, system: String, prompt: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "gpt-4o-mini",
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": prompt]
            ]
        ])

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else {
            throw NSError(domain: "OneMacAI", code: -1)
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
