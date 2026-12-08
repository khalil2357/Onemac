import SwiftUI
import AppKit

public struct GitHubReposSectionView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        HStack(spacing: 14) {
            // Left: Repository Cards List
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Filter repositories…", text: $github.repoSearchQuery)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        github.showCreateRepoSheet = true
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                List(github.filteredRepositories) { repo in
                    let isSelected = github.selectedRepo?.id == repo.id
                    Button {
                        Task { await github.selectRepository(repo) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(repo.name)
                                    .font(.body.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(repo.isPrivate ? "Private" : "Public")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.16), in: Capsule())
                            }
                            if let desc = repo.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            HStack(spacing: 10) {
                                if let lang = repo.language {
                                    Text(lang)
                                }
                                Label("\(repo.stargazersCount)", systemImage: "star")
                                Label("\(repo.forksCount)", systemImage: "tuningfork")
                                Label("\(repo.openIssuesCount)", systemImage: "exclamationmark.circle")
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset)
            }
            .frame(width: 310)

            Divider()

            // Right: Selected Repository Dashboard & Analytics
            if let repo = github.selectedRepo {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        repoDetailHeader(repo)
                        repoAnalyticsCards(repo)
                        languagesBreakdown
                        contributorsSection
                        recentCommitsSection
                    }
                    .padding(.trailing, 6)
                }
            } else {
                ContentUnavailableView(
                    "Select a Repository",
                    systemImage: "books.vertical",
                    description: Text("Choose a repository on the left or create a new one.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $github.showCreateRepoSheet) {
            CreateRepositorySheet(github: github)
        }
        .sheet(isPresented: $github.showEditRepoSheet) {
            EditRepositorySheet(github: github)
        }
        .alert("Delete Repository?", isPresented: $github.showDeleteRepoConfirmation) {
            TextField("Type repository name to confirm", text: $github.deleteRepoConfirmName)
            Button("Cancel", role: .cancel) { github.deleteRepoConfirmName = "" }
            Button("Delete Permanently", role: .destructive) {
                github.deleteSelectedRepository()
            }
        } message: {
            Text("Type '\(github.selectedRepo?.name ?? "")' to permanently delete this repository on GitHub.")
        }
    }

    private func repoDetailHeader(_ repo: GitHubRepo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(repo.fullName)
                        .font(.title3.bold())
                    if let desc = repo.description, !desc.isEmpty {
                        Text(desc)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Picker("Branch", selection: Binding(
                    get: { github.selectedBranch },
                    set: { br in
                        github.selectedBranch = br
                        Task { await github.refreshSelectedRepoRemoteDetails() }
                    }
                )) {
                    ForEach(github.branches) { br in
                        Text(br.name).tag(br.name)
                    }
                }
                .frame(width: 150)
            }

            HStack(spacing: 8) {
                Button {
                    github.cloneSelectedRepository()
                } label: {
                    Label("Clone", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    github.attachExistingLocalFolder()
                } label: {
                    Label(github.localRepoURL == nil ? "Link Local Folder" : "Linked ✓", systemImage: "folder")
                }
                .buttonStyle(.bordered)

                Button("Open on GitHub") {
                    if let url = URL(string: repo.htmlUrl) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)

                Button("Edit") {
                    github.prepareEditRepo()
                }
                .buttonStyle(.bordered)

                Button("Delete", role: .destructive) {
                    github.deleteRepoConfirmName = ""
                    github.showDeleteRepoConfirmation = true
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func repoAnalyticsCards(_ repo: GitHubRepo) -> some View {
        HStack(spacing: 10) {
            statTile(title: "Stars", value: "\(repo.stargazersCount)", icon: "star.fill", tint: .yellow)
            statTile(title: "Forks", value: "\(repo.forksCount)", icon: "tuningfork", tint: .blue)
            statTile(title: "Open Issues", value: "\(repo.openIssuesCount)", icon: "exclamationmark.circle", tint: .orange)
            statTile(title: "Branches", value: "\(github.branches.count)", icon: "arrow.triangle.branch", tint: .purple)
            statTile(title: "Releases", value: "\(github.releases.count)", icon: "tag", tint: .green)
        }
    }

    private func statTile(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption2)
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.bold().monospacedDigit())
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var languagesBreakdown: some View {
        if !github.repoLanguages.isEmpty {
            let total = max(1, github.repoLanguages.values.reduce(0, +))
            let sorted = github.repoLanguages.sorted { $0.value > $1.value }.prefix(6)
            VStack(alignment: .leading, spacing: 8) {
                Text("Languages")
                    .font(.headline)
                ForEach(Array(sorted), id: \.key) { lang, bytes in
                    let pct = (Double(bytes) / Double(total)) * 100.0
                    HStack {
                        Text(lang).font(.caption).frame(width: 110, alignment: .leading)
                        ProgressView(value: pct / 100.0)
                        Text(String(format: "%.1f%%", pct))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 50, alignment: .trailing)
                    }
                }
            }
            .padding(14)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    private var contributorsSection: some View {
        if !github.repoContributors.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Top Contributors")
                    .font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(github.repoContributors.prefix(12)) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("@\(c.login)")
                                    .font(.caption.weight(.semibold))
                                Text("\(c.contributions) commits")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    private var recentCommitsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Commits on \(github.selectedBranch)")
                .font(.headline)
            ForEach(github.commits.prefix(12)) { commit in
                HStack(alignment: .top, spacing: 10) {
                    Text(String(commit.sha.prefix(7)))
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(commit.commit.message.components(separatedBy: "\n").first ?? commit.commit.message)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text("\(commit.commit.author?.name ?? commit.author?.login ?? "Unknown")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 3)
            }
        }
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct CreateRepositorySheet: View {
    @ObservedObject var github: GitHubCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create GitHub Repository").font(.headline)
            TextField("Repository name", text: $github.newRepoName)
                .textFieldStyle(.roundedBorder)
            TextField("Description (optional)", text: $github.newRepoDescription)
                .textFieldStyle(.roundedBorder)
            Toggle("Private repository", isOn: $github.newRepoPrivate)
            Toggle("Initialize with README", isOn: $github.newRepoAutoInit)
            HStack {
                Spacer()
                Button("Cancel") { github.showCreateRepoSheet = false }
                Button("Create") { github.createRepository() }
                    .buttonStyle(.borderedProminent)
                    .disabled(github.newRepoName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

private struct EditRepositorySheet: View {
    @ObservedObject var github: GitHubCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit \(github.selectedRepo?.name ?? "Repository")").font(.headline)
            TextField("Description", text: $github.editRepoDescription)
                .textFieldStyle(.roundedBorder)
            TextField("Default branch", text: $github.editRepoDefaultBranch)
                .textFieldStyle(.roundedBorder)
            Toggle("Private repository", isOn: $github.editRepoPrivate)
            Toggle("Archive repository", isOn: $github.editRepoArchived)
            HStack {
                Spacer()
                Button("Cancel") { github.showEditRepoSheet = false }
                Button("Save Changes") { github.commitEditRepo() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
