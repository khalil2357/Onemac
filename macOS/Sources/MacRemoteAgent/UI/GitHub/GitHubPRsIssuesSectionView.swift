import SwiftUI
import AppKit

public struct GitHubPRsIssuesSectionView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $github.prIssueSubTab) {
                    Text("Pull Requests (\(github.pullRequests.count))").tag(0)
                    Text("Issues (\(github.issues.count))").tag(1)
                    Text("Discussions (\(github.discussions.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 480)
                Spacer()
                if github.prIssueSubTab == 0 {
                    Button {
                        github.newPRBase = github.selectedRepo?.defaultBranch ?? "main"
                        github.newPRHead = github.selectedBranch
                        github.showCreatePRSheet = true
                    } label: {
                        Label("New Pull Request", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                } else if github.prIssueSubTab == 1 {
                    Button {
                        github.showCreateIssueSheet = true
                    } label: {
                        Label("New Issue", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            switch github.prIssueSubTab {
            case 0: pullRequestsView
            case 1: issuesView
            default: discussionsView
            }
        }
        .sheet(isPresented: $github.showCreatePRSheet) {
            CreatePRSheet(github: github)
        }
        .sheet(isPresented: $github.showCreateIssueSheet) {
            CreateIssueSheet(github: github)
        }
        .sheet(item: $github.issueCommentTarget) { issue in
            CommentSheet(title: "Comment on Issue #\(issue.number)", text: $github.issueCommentDraft) {
                github.issueCommentTarget = nil
            } onSubmit: {
                github.postIssueComment()
            }
        }
        .sheet(item: $github.discussionCommentTarget) { disc in
            CommentSheet(title: "Reply to Discussion #\(disc.number)", text: $github.discussionCommentDraft) {
                github.discussionCommentTarget = nil
            } onSubmit: {
                github.postDiscussionComment()
            }
        }
    }

    private var pullRequestsView: some View {
        HStack(spacing: 12) {
            List(github.pullRequests) { pr in
                Button {
                    github.inspectPullRequest(pr)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("#\(pr.number) \(pr.title)")
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text(pr.state.uppercased())
                                .font(.caption2.bold())
                                .foregroundStyle(pr.state == "open" ? .green : .purple)
                        }
                        Text("\(pr.head.ref) → \(pr.base.ref) • @\(pr.user.login)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        github.selectedPR?.id == pr.id ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .frame(width: 340)

            Divider()

            if let pr = github.selectedPR {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("#\(pr.number) \(pr.title)").font(.title3.bold())
                                Text("@\(pr.user.login) wants to merge \(pr.head.ref) into \(pr.base.ref)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if pr.state == "open" {
                                Button("Merge PR") { github.mergeSelectedPR() }
                                    .buttonStyle(.borderedProminent)
                            }
                        }

                        if let body = pr.body, !body.isEmpty {
                            Text(body)
                                .font(.body)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }

                        // AI Code Review Assistant
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("AI Code Review Assistant", systemImage: "sparkles")
                                    .font(.headline)
                                Spacer()
                                Button("Analyze PR Diff") { github.runAIReviewOnSelectedPR() }
                                    .buttonStyle(.bordered)
                            }
                            if !github.prAIReviewSummary.isEmpty {
                                Text(github.prAIReviewSummary).font(.caption)
                            }
                            ForEach(github.prAIFindings) { f in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(f.severity)
                                        .font(.caption2.bold())
                                        .foregroundStyle(f.severity == "Security" ? .red : .orange)
                                    Text("\(f.file): \(f.detail)")
                                        .font(.caption)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                        // Submit Review
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Submit Review").font(.headline)
                            TextEditor(text: $github.prReviewBody)
                                .frame(height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                            HStack {
                                Button("Comment") { github.submitPRReview(event: "COMMENT") }.buttonStyle(.bordered)
                                Button("Request Changes") { github.submitPRReview(event: "REQUEST_CHANGES") }.buttonStyle(.bordered)
                                Button("Approve") { github.submitPRReview(event: "APPROVE") }.buttonStyle(.borderedProminent)
                            }
                        }

                        // Changed files
                        Text("Changed Files (\(github.prFiles.count))").font(.headline)
                        ForEach(github.prFiles) { file in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(file.filename).font(.caption.monospaced().bold())
                                    Spacer()
                                    Text("+\(file.additions) -\(file.deletions)").font(.caption.monospacedDigit())
                                }
                                if let patch = file.patch {
                                    Text(patch)
                                        .font(.caption2.monospaced())
                                        .lineLimit(12)
                                }
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            } else {
                ContentUnavailableView("Select a Pull Request", systemImage: "arrow.triangle.pull")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var issuesView: some View {
        List(github.issues) { issue in
            HStack(spacing: 12) {
                Image(systemName: issue.state == "open" ? "circle.dotted" : "checkmark.circle.fill")
                    .foregroundStyle(issue.state == "open" ? .green : .purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("#\(issue.number) \(issue.title)").font(.body.weight(.medium))
                    Text("@\(issue.user.login) • \(issue.comments) comments")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Comment") {
                    github.issueCommentDraft = ""
                    github.issueCommentTarget = issue
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(issue.state == "open" ? "Close" : "Reopen") {
                    github.toggleIssueState(issue)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .listStyle(.inset)
    }

    @ViewBuilder
    private var discussionsView: some View {
        if github.discussions.isEmpty {
            ContentUnavailableView(
                "No Discussions",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("No GitHub Discussions found for this repository (or Discussions are disabled).")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(github.discussions) { disc in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("#\(disc.number) \(disc.title)").font(.body.weight(.medium))
                        Text("\(disc.categoryName) • @\(disc.authorLogin) • \(disc.commentCount) replies")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reply") {
                        github.discussionCommentDraft = ""
                        github.discussionCommentTarget = disc
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("Open") {
                        if let url = URL(string: disc.url) { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .listStyle(.inset)
        }
    }
}

private struct CreatePRSheet: View {
    @ObservedObject var github: GitHubCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Create Pull Request").font(.headline)
            TextField("Title", text: $github.newPRTitle).textFieldStyle(.roundedBorder)
            HStack {
                TextField("Head branch", text: $github.newPRHead).textFieldStyle(.roundedBorder)
                Text("→")
                TextField("Base branch", text: $github.newPRBase).textFieldStyle(.roundedBorder)
            }
            TextEditor(text: $github.newPRBody)
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Spacer()
                Button("Cancel") { github.showCreatePRSheet = false }
                Button("Create PR") { github.createPullRequest() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

private struct CreateIssueSheet: View {
    @ObservedObject var github: GitHubCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Create Issue").font(.headline)
            TextField("Issue title", text: $github.newIssueTitle).textFieldStyle(.roundedBorder)
            TextEditor(text: $github.newIssueBody)
                .frame(height: 140)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Spacer()
                Button("Cancel") { github.showCreateIssueSheet = false }
                Button("Create Issue") { github.createIssue() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

private struct CommentSheet: View {
    let title: String
    @Binding var text: String
    let onCancel: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            TextEditor(text: $text)
                .frame(height: 140)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Post Comment", action: onSubmit).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
