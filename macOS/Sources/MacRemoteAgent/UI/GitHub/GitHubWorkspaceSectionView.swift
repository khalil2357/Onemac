import SwiftUI

public struct GitHubWorkspaceSectionView: View {
    @ObservedObject var github: GitHubCoordinator

    public init(github: GitHubCoordinator) {
        self.github = github
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $github.workspaceSubTab) {
                    Text("Local Git").tag(0)
                    Text("Remote Files").tag(1)
                    Text("Branch Graph").tag(2)
                    Text("Conflicts").tag(3)
                    Text("Git Terminal").tag(4)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 540)

                Spacer()

                if let url = github.localRepoURL {
                    Text(url.lastPathComponent)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Button("Refresh Git") { github.refreshLocalGit() }
                        .buttonStyle(.bordered)
                } else if github.selectedRepo != nil {
                    Button("Clone Repo") { github.cloneSelectedRepository() }
                        .buttonStyle(.borderedProminent)
                    Button("Link Folder") { github.attachExistingLocalFolder() }
                        .buttonStyle(.bordered)
                }
            }

            switch github.workspaceSubTab {
            case 0: localChangesView
            case 1: remoteFilesView
            case 2: branchGraphView
            case 3: conflictsView
            default: gitTerminalView
            }
        }
        .sheet(item: $github.editingRemoteFile) { file in
            EditRemoteFileSheet(github: github, file: file)
        }
        .sheet(isPresented: $github.showNewRemoteFileSheet) {
            CreateRemoteFileSheet(github: github)
        }
        .alert("Delete Remote File?", isPresented: Binding(
            get: { github.pendingDeleteRemoteFile != nil },
            set: { if !$0 { github.pendingDeleteRemoteFile = nil } }
        ), presenting: github.pendingDeleteRemoteFile) { _ in
            Button("Cancel", role: .cancel) { github.pendingDeleteRemoteFile = nil }
            Button("Delete", role: .destructive) { github.confirmDeleteRemoteFile() }
        } message: { file in
            Text("Delete \(file.path) from branch \(github.selectedBranch)?")
        }
    }

    // MARK: - 0. Local Git Changes & Commit

    @ViewBuilder
    private var localChangesView: some View {
        if let status = github.localStatus {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label(status.currentBranch, systemImage: "arrow.triangle.branch")
                        .font(.headline)
                    if status.ahead > 0 || status.behind > 0 {
                        Text("↑\(status.ahead) ↓\(status.behind)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.16), in: Capsule())
                    }
                    Spacer()
                    TextField("Switch or new branch…", text: $github.localBranchInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                    Button("Checkout") { github.checkoutLocalBranch(create: false) }
                        .buttonStyle(.bordered)
                        .disabled(github.localBranchInput.isEmpty)
                    Button("New Branch") { github.checkoutLocalBranch(create: true) }
                        .buttonStyle(.bordered)
                        .disabled(github.localBranchInput.isEmpty)
                    Button("Pull") { github.runLocalPull() }
                        .buttonStyle(.bordered)
                    Button("Push") { github.runLocalPush() }
                        .buttonStyle(.borderedProminent)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Working Tree Changes (\(status.changes.count))")
                            .font(.subheadline.bold())
                        if status.changes.isEmpty {
                            ContentUnavailableView("Clean Working Tree", systemImage: "checkmark.circle", description: Text("No modified or untracked files."))
                        } else {
                            List(status.changes) { ch in
                                HStack {
                                    Text(ch.statusCode)
                                        .font(.caption.monospaced().bold())
                                        .foregroundStyle(ch.isConflicted ? .red : (ch.isUntracked ? .green : .orange))
                                        .frame(width: 28)
                                    Text(ch.path)
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    if ch.isConflicted {
                                        Button("Resolve") {
                                            github.openConflictResolver(for: ch.path)
                                            github.workspaceSubTab = 3
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    } else if ch.isStaged && !ch.isUntracked {
                                        Button("Unstage") { github.unstageFile(ch.path) }
                                            .buttonStyle(.borderless)
                                            .font(.caption)
                                    } else {
                                        Button("Stage") { github.stageFile(ch.path) }
                                            .buttonStyle(.borderless)
                                            .font(.caption)
                                    }
                                }
                            }
                            .listStyle(.inset)
                        }
                    }
                    .frame(width: 340)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Diff & Commit")
                                .font(.subheadline.bold())
                            Spacer()
                            Button {
                                github.suggestAICommitMessage()
                            } label: {
                                Label("AI Suggest Commit", systemImage: "sparkles")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        ScrollView {
                            Text(github.localDiffText.isEmpty ? "(No unstaged/staged diff output)" : github.localDiffText)
                                .font(.system(.caption, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                        TextEditor(text: $github.commitMessageDraft)
                            .font(.body)
                            .frame(height: 68)
                            .padding(4)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))

                        HStack {
                            Spacer()
                            Button("Stage All & Commit") {
                                github.stageAllAndCommit()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(github.commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView(
                "No Local Git Folder Linked",
                systemImage: "folder.badge.plus",
                description: Text("Clone the selected repository or link an existing local Git directory to commit, push, pull, inspect conflicts, and use the Git terminal.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 1. Remote Files Explorer

    @ViewBuilder
    private var remoteFilesView: some View {
        if github.selectedRepo != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("/\(github.currentRemotePath)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !github.currentRemotePath.isEmpty {
                        Button("Up") {
                            let parent = github.currentRemotePath.contains("/")
                                ? String(github.currentRemotePath.split(separator: "/").dropLast().joined(separator: "/"))
                                : ""
                            github.openRemoteDirectory(parent)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button {
                        github.newRemoteFilePath = github.currentRemotePath.isEmpty ? "" : "\(github.currentRemotePath)/"
                        github.showNewRemoteFileSheet = true
                    } label: {
                        Label("New File", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                List(github.remoteFiles) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.isDirectory ? "folder.fill" : "doc.text")
                            .foregroundStyle(item.isDirectory ? .blue : .secondary)
                        Text(item.name)
                            .font(.body)
                        Spacer()
                        if !item.isDirectory {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button("View / Edit") {
                                github.openRemoteFileForEditing(item)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button(role: .destructive) {
                                github.pendingDeleteRemoteFile = item
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button("Open") {
                                github.openRemoteDirectory(item.path)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .listStyle(.inset)
            }
        } else {
            ContentUnavailableView("Select a Repository", systemImage: "folder")
        }
    }

    // MARK: - 2. Visual Git History & Branch Graph

    private var branchGraphView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("New branch from \(github.selectedBranch)", text: $github.newBranchName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                Button("Create Branch") { github.createRemoteBranch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(github.newBranchName.isEmpty)

                Divider().frame(height: 20)

                Picker("Merge into \(github.selectedBranch):", selection: $github.mergeHeadBranch) {
                    Text("Select branch").tag("")
                    ForEach(github.branches.filter { $0.name != github.selectedBranch }) { br in
                        Text(br.name).tag(br.name)
                    }
                }
                .frame(width: 220)
                Button("Merge") { github.mergeRemoteBranch() }
                    .buttonStyle(.bordered)
                    .disabled(github.mergeHeadBranch.isEmpty)

                Spacer()
            }

            if !github.localGraphNodes.isEmpty {
                List(github.localGraphNodes) { node in
                    HStack(spacing: 10) {
                        GraphLaneView(lane: node.lane, totalLanes: node.activeLanesCount, isMerge: node.parents.count > 1)
                            .frame(width: CGFloat(max(2, node.activeLanesCount)) * 16, height: 28)

                        Text(node.shortSha)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)

                        ForEach(node.refs, id: \.self) { ref in
                            Text(ref)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                        }

                        Text(node.message)
                            .font(.subheadline)
                            .lineLimit(1)

                        Spacer()

                        Text("\(node.authorName) • \(node.dateText)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            } else {
                List(github.commits) { commit in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 10, height: 10)
                        Text(String(commit.sha.prefix(7)))
                            .font(.caption.monospaced())
                        Text(commit.commit.message.components(separatedBy: "\n").first ?? commit.commit.message)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        Text(commit.commit.author?.name ?? commit.author?.login ?? "")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: - 3. Merge Conflict Resolver

    @ViewBuilder
    private var conflictsView: some View {
        let conflicted = github.localStatus?.changes.filter(\.isConflicted) ?? []
        if conflicted.isEmpty && github.activeConflictFile == nil {
            ContentUnavailableView(
                "No Merge Conflicts",
                systemImage: "checkmark.seal",
                description: Text("Conflicted files in your linked local repository will appear here with side-by-side resolution.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ForEach(conflicted) { ch in
                        Button(ch.path) {
                            github.openConflictResolver(for: ch.path)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let conflict = github.activeConflictFile {
                    HStack {
                        Text("Resolving: \(conflict.path)").font(.headline)
                        Spacer()
                        Button("Accept Current (Ours)") { github.resolveConflict(choice: .ours) }
                            .buttonStyle(.bordered)
                        Button("Accept Incoming (Theirs)") { github.resolveConflict(choice: .theirs) }
                            .buttonStyle(.bordered)
                        Button("Accept Both") { github.resolveConflict(choice: .both) }
                            .buttonStyle(.borderedProminent)
                    }
                    List(conflict.hunks) { hunk in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ours (\(hunk.oursLabel))").font(.caption.bold()).foregroundStyle(.blue)
                                Text(hunk.oursContent).font(.caption.monospaced())
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Theirs (\(hunk.theirsLabel))").font(.caption.bold()).foregroundStyle(.purple)
                                Text(hunk.theirsContent).font(.caption.monospaced())
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .listStyle(.inset)
                }
            }
        }
    }

    // MARK: - 4. Integrated Git Terminal

    private var gitTerminalView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(["git status", "git log --oneline -15", "git branch -a", "git remote -v", "git diff --stat"], id: \.self) { cmd in
                    Button(cmd) {
                        github.terminalCommandInput = cmd
                        github.runTerminalGitCommand(cmd)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Spacer()
                Button("Clear") { github.terminalOutputLog = "" }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }

            ScrollView {
                Text(github.terminalOutputLog.isEmpty ? "Run any git command below in \(github.localRepoURL?.path ?? "(no local repo linked)")…" : github.terminalOutputLog)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.green)

            HStack(spacing: 8) {
                TextField("git …", text: $github.terminalCommandInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .onSubmit {
                        github.runTerminalGitCommand()
                    }
                Button("Run") {
                    github.runTerminalGitCommand()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct GraphLaneView: View {
    let lane: Int
    let totalLanes: Int
    let isMerge: Bool

    private let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal]

    var body: some View {
        Canvas { ctx, size in
            let spacing: CGFloat = 14
            for i in 0..<max(1, totalLanes) {
                let x = CGFloat(i) * spacing + 8
                let path = Path { p in
                    p.move(to: CGPoint(x: x, y: 0))
                    p.addLine(to: CGPoint(x: x, y: size.height))
                }
                ctx.stroke(path, with: .color(palette[i % palette.count].opacity(0.35)), lineWidth: 2)
            }
            let cx = CGFloat(lane) * spacing + 8
            let cy = size.height / 2
            let r: CGFloat = isMerge ? 5.5 : 4.2
            let dot = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ctx.fill(dot, with: .color(palette[lane % palette.count]))
        }
    }
}

private struct EditRemoteFileSheet: View {
    @ObservedObject var github: GitHubCoordinator
    let file: GitHubContentItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit \(file.path) (\(github.selectedBranch))").font(.headline)
            TextEditor(text: $github.remoteFileEditorContent)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 280)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            TextField("Commit message", text: $github.remoteFileCommitMessage)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { github.editingRemoteFile = nil }
                Button("Commit Changes") { github.saveRemoteFileEdit() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 640, height: 460)
    }
}

private struct CreateRemoteFileSheet: View {
    @ObservedObject var github: GitHubCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create File on \(github.selectedBranch)").font(.headline)
            TextField("File path (e.g. docs/notes.md)", text: $github.newRemoteFilePath)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $github.newRemoteFileContent)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            TextField("Commit message", text: $github.newRemoteFileMessage)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { github.showNewRemoteFileSheet = false }
                Button("Create & Commit") { github.createRemoteFile() }
                    .buttonStyle(.borderedProminent)
                    .disabled(github.newRemoteFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 600, height: 420)
    }
}
