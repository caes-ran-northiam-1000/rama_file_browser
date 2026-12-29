import AppKit
import SwiftUI

/// Repository status and conservative Git actions. Discard never invokes `git clean`.
struct GitPanel: View {
    let folderURL: URL?
    var isStandalone = false
    var onOpenStandalone: (() -> Void)?

    @State private var status: GitStatus?
    @State private var branches: [GitBranch] = []
    @State private var remotes: [String] = []
    @State private var githubConnection: GitHubConnection?
    @State private var githubConnectionError: String?
    @State private var selectedSection: GitPanelSection = .changes
    @State private var errorMessage: String?
    @State private var commitMessage = ""
    @State private var isBusy = false
    @State private var isRefreshing = false
    @State private var refreshGeneration = 0
    @State private var lastLoadedFolderPath: String?
    @State private var pendingTrackedDiscard: GitEntry?
    @State private var pendingUntrackedTrash: GitEntry?
    @State private var selectedDiffRequest: GitFileDiffRequest?
    @AppStorage("rbwm.git.diff.presentation") private var diffPresentationRaw = GitDiffPresentation.inline.rawValue
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    private let service = GitService()

    private var gitOverridePath: String? {
        UserDefaults.standard.string(forKey: "rbwm.gitPathOverride")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isStandalone ? 16 : 10) {
            gitHeader
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            sectionPicker
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if selectedSection == .myRepo {
                GitMyRepositoriesPanel()
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if let status {
                if selectedSection == .branches {
                    GitBranchesPanel(
                        status: status,
                        branches: branches,
                        remotes: remotes,
                        githubConnection: githubConnection,
                        githubConnectionError: githubConnectionError,
                        gitOverridePath: gitOverridePath,
                        onRefresh: refresh
                    )
                } else if selectedSection == .history {
                    GitHistoryPanel(status: status, gitOverridePath: gitOverridePath)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 9) {
                            Menu {
                                ForEach(branches.filter { !$0.isRemote }, id: \.id) { branch in
                                    Button {
                                        guard branch.name != status.branch else { return }
                                        Task {
                                            _ = await perform {
                                                try await service.checkoutBranch(
                                                    branch.name,
                                                    in: status.root,
                                                    overridePath: gitOverridePath
                                                )
                                            }
                                        }
                                    } label: {
                                        if branch.name == status.branch {
                                            Label(branch.name, systemImage: "checkmark")
                                        } else {
                                            Text(branch.name)
                                        }
                                    }
                                    .disabled(isBusy || branch.name == status.branch)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(
                                        systemName: status.pillState == .conflicts
                                            ? "exclamationmark.triangle.fill"
                                            : "arrow.triangle.branch"
                                    )
                                    Text(status.branch ?? status.shortHead ?? "Detached HEAD")
                                        .rbwmFont(size: 15, weight: .semibold)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.themeAccent)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(Color.searchAddressBackground, in: Capsule())
                            }
                            .menuStyle(.borderlessButton)
                            .accessibilityLabel("Local branches")
                            .accessibilityIdentifier("git.branch.selector")

                            let stagedCount = status.entries.filter { $0.index != nil }.count
                            let unstagedCount = status.entries.filter {
                                $0.worktree != nil || $0.isUntracked
                            }.count
                            Text(
                                "\(status.entries.count) changed files · \(stagedCount) staged · \(unstagedCount) unstaged · ↑\(status.ahead) ↓\(status.behind)"
                            )
                            .rbwmFont(size: 12)
                            .foregroundStyle(Color.textSecondary)
                            .lineLimit(2)
                            if let upstream = status.upstream {
                                Text("Tracking \(upstream)")
                                    .rbwmFont(size: 11)
                                    .foregroundStyle(Color.textSecondary)
                            } else if remotes.isEmpty {
                                Text("No remote configured")
                                    .rbwmFont(size: 11)
                                    .foregroundStyle(Color.textSecondary)
                            } else {
                                Text("No upstream branch configured")
                                    .rbwmFont(size: 11)
                                    .foregroundStyle(Color.textSecondary)
                            }
                            if !remotes.isEmpty {
                                Text("Remotes: \(remotes.joined(separator: ", "))")
                                    .rbwmFont(size: 11)
                                    .foregroundStyle(Color.textSecondary)
                                    .lineLimit(1)
                            }
                            Divider()
                            if status.entries.isEmpty {
                                ContentUnavailableView(
                                    status.ahead > 0
                                        ? "Working tree clean · commits to push"
                                        : "Working tree clean",
                                    systemImage: status.ahead > 0
                                        ? "arrow.up.circle"
                                        : "checkmark.circle",
                                    description: Text(
                                        status.ahead > 0
                                            ? "Your local branch has commits that have not been pushed."
                                            : "No staged, modified or untracked files."
                                    )
                                )
                            } else {
                                HStack {
                                    Text("Changes")
                                        .rbwmFont(size: 12, weight: .semibold)
                                        .foregroundStyle(Color.textSecondary)
                                    Spacer()
                                    Button("Stage All") {
                                        Task {
                                            _ = await perform {
                                                try await service.stageAll(
                                                    in: status.root,
                                                    overridePath: gitOverridePath
                                                )
                                            }
                                        }
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(unstagedCount == 0 || isBusy)
                                    .accessibilityIdentifier("git.stageAll")
                                }
                                LazyVStack(spacing: 0) {
                                    ForEach(status.entries) { entry in
                                        HStack(spacing: 8) {
                                            Group {
                                                if entry.worktree != nil || entry.isUntracked || entry.index != nil {
                                                    Button {
                                                        showDiff(for: entry, in: status.root)
                                                    } label: {
                                                        changedFileDescription(entry)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .accessibilityHint("Show unstaged diff")
                                                } else {
                                                    changedFileDescription(entry)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            Spacer(minLength: 4)
                                            if entry.isUntracked || entry.worktree != nil {
                                                Button("Stage") {
                                                    Task {
                                                        _ = await perform {
                                                            try await service.stage(
                                                                entry.path,
                                                                in: status.root,
                                                                overridePath: gitOverridePath
                                                            )
                                                        }
                                                    }
                                                }
                                                .buttonStyle(.borderless)
                                                .disabled(isBusy)
                                            }
                                            if entry.index != nil {
                                                Button("Unstage") {
                                                    Task {
                                                        _ = await perform {
                                                            try await service.unstage(
                                                                entry.path,
                                                                in: status.root,
                                                                overridePath: gitOverridePath
                                                            )
                                                        }
                                                    }
                                                }
                                                .buttonStyle(.borderless)
                                                .disabled(isBusy)
                                            }
                                            Menu {
                                                if entry.isUntracked {
                                                    Button(
                                                        "Move untracked file to Bin…",
                                                        role: .destructive
                                                    ) {
                                                        pendingUntrackedTrash = entry
                                                    }
                                                } else if entry.worktree != nil {
                                                    Button(
                                                        "Discard unstaged changes…",
                                                        role: .destructive
                                                    ) {
                                                        pendingTrackedDiscard = entry
                                                    }
                                                }
                                                Button("Reveal in Finder") {
                                                    NSWorkspace.shared.activateFileViewerSelecting([
                                                        status.root.appendingPathComponent(entry.path)
                                                    ])
                                                }
                                                Button("Copy Relative Path") {
                                                    NSPasteboard.general.clearContents()
                                                    NSPasteboard.general.setString(
                                                        entry.path,
                                                        forType: .string
                                                    )
                                                }
                                            } label: {
                                                Image(systemName: "ellipsis.circle")
                                            }
                                            .menuStyle(.borderlessButton)
                                            .accessibilityLabel("Actions for \(entry.path)")
                                        }
                                        .padding(.vertical, 3)
                                        .overlay(alignment: .bottom) { Divider() }
                                    }
                                }
                            }
                            TextField("Commit message", text: $commitMessage)
                                .rbwmTextInputShortcutScope()
                                .textFieldStyle(.roundedBorder)
                            Button("Commit staged changes") {
                                Task {
                                    if await perform({
                                        try await service.commit(
                                            commitMessage,
                                            in: status.root,
                                            overridePath: gitOverridePath
                                        )
                                    }) {
                                        commitMessage = ""
                                    }
                                }
                            }
                            .disabled(
                                commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || !status.entries.contains(where: { $0.index != nil })
                                    || isBusy
                            )
                            HStack {
                                Button("Pull --ff-only") {
                                    Task {
                                        _ = await perform {
                                            try await service.pullFastForward(
                                                in: status.root,
                                                overridePath: gitOverridePath
                                            )
                                        }
                                    }
                                }
                                .disabled(status.upstream == nil || isBusy)
                                Button("Push") {
                                    Task {
                                        _ = await perform {
                                            try await service.push(
                                                in: status.root,
                                                overridePath: gitOverridePath
                                            )
                                        }
                                    }
                                }
                                .disabled(status.upstream == nil || status.ahead == 0 || isBusy)
                                if status.upstream == nil, !remotes.isEmpty {
                                    Menu("Publish Branch") {
                                        ForEach(remotes, id: \.self) { remote in
                                            Button(remote) {
                                                Task {
                                                    _ = await perform {
                                                        try await service.publishBranch(
                                                            to: remote,
                                                            in: status.root,
                                                            overridePath: gitOverridePath
                                                        )
                                                    }
                                                }
                                            }
                                            .disabled(
                                                isBusy || status.branch == nil
                                                    || status.shortHead == nil
                                            )
                                        }
                                    }
                                    .accessibilityIdentifier("git.publishBranch")
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            } else if isRefreshing {
                ProgressView("Checking this folder for a Git repository…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView(
                    "Git status unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
            } else {
                ContentUnavailableView(
                    "No Git repository",
                    systemImage: "arrow.triangle.branch",
                    description: Text("Open a folder inside a Git repository to inspect its status.")
                )
            }
            if let request = selectedDiffRequest {
                GitInlineDiffPanel(
                    entry: request.entry,
                    root: request.root,
                    gitOverridePath: gitOverridePath,
                    scope: request.scope,
                    onClose: { selectedDiffRequest = nil }
                )
                .frame(height: 260)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let errorMessage, status != nil {
                Text(errorMessage).rbwmFont(size: 12).foregroundStyle(.red)
            }
        }
        .padding(isStandalone ? 22 : 12)
        .frame(minWidth: isStandalone ? 900 : nil, minHeight: isStandalone ? 680 : nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isStandalone ? Color.canvasBackground : Color.sidePanelBackground)
        .rbwmAnimate(selectedDiffRequest?.id ?? "", using: RBWMMotion.disclosure)
        .confirmationDialog(
            "Discard unstaged changes to \(pendingTrackedDiscard?.path ?? "this file")?",
            isPresented: Binding(
                get: { pendingTrackedDiscard != nil },
                set: { if !$0 { pendingTrackedDiscard = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Discard Working-Copy Changes", role: .destructive) {
                guard let entry = pendingTrackedDiscard, let status else { return }
                pendingTrackedDiscard = nil
                Task {
                    _ = await perform {
                        try await service.discardTrackedChanges(
                            entry.path,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingTrackedDiscard = nil }
        } message: {
            Text("This restores the tracked file to its index version. Staged changes are not removed.")
        }
        .confirmationDialog(
            "Move \(pendingUntrackedTrash?.path ?? "this file") to the Bin?",
            isPresented: Binding(
                get: { pendingUntrackedTrash != nil },
                set: { if !$0 { pendingUntrackedTrash = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Move to Bin", role: .destructive) {
                guard let entry = pendingUntrackedTrash, let status else { return }
                pendingUntrackedTrash = nil
                let url = status.root.appendingPathComponent(entry.path)
                Task {
                    do {
                        let undo = try await Task.detached {
                            try FileOperations().trashUndoable(url)
                        }.value
                        if let undo {
                            await FileUndoCoordinator.shared.registerDurably(undo, with: undoManager)
                        }
                        NotificationCenter.default.post(
                            name: .rbwmFolderContentsChanged,
                            object: status.root
                        )
                        await refresh()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingUntrackedTrash = nil }
        } message: {
            Text("RBWM moves untracked files to the macOS Bin. It never runs git clean.")
        }
        .task(id: folderURL?.path) { await refresh() }
        .onDisappear {
            refreshGeneration &+= 1
            isRefreshing = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmGitSettingsChanged)) { _ in
            Task { await refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmGitHubConnectionChanged)) { _ in
            refreshGitHubConnection()
        }
    }

    private var gitHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: isStandalone ? 22 : 15, weight: .semibold))
                .foregroundStyle(Color.themeAccent)
                .frame(width: isStandalone ? 46 : 32, height: isStandalone ? 46 : 32)
                .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text(isStandalone ? "Git Workspace" : "Git")
                    .rbwmFont(size: isStandalone ? 22 : 17, weight: .bold)
                if let status {
                    Text(status.root.path)
                        .rbwmFont(size: isStandalone ? 11 : 9)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("Repository changes, branches, history and GitHub")
                        .rbwmFont(size: isStandalone ? 11 : 9)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            Spacer(minLength: 6)
            if !isStandalone, let onOpenStandalone {
                Button(action: onOpenStandalone) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Open Git in a standalone window")
                .help("Open full Git workspace")
            }
            Button {
                Task { await refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 28)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Refresh Git status")
            .disabled(isBusy || isRefreshing)
        }
        .padding(.bottom, isStandalone ? 2 : 0)
        .rbwmSurfaceMotion()
    }

    private var sectionPicker: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 92), spacing: 6)],
            alignment: .leading,
            spacing: 6
        ) {
            ForEach(GitPanelSection.allCases) { section in
                Button {
                    selectedSection = section
                } label: {
                    Text(section.title)
                        .rbwmFont(size: 12, weight: selectedSection == section ? .semibold : .medium)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(selectedSection == section ? Color.white : Color.textPrimary)
                        .background(
                            selectedSection == section ? Color.themeAccent : Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("git.panel.section.\(section.rawValue)")
                .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("git.panel.section")
        .rbwmAnimate(selectedSection, using: RBWMMotion.disclosure)
    }

    private func showDiff(for entry: GitEntry, in root: URL) {
        if GitDiffPresentation(rawValue: diffPresentationRaw) == .window {
            selectedDiffRequest = nil
            let scope: GitDiffScope = entry.worktree == nil && entry.index != nil ? .staged : .unstaged
            openWindow(value: GitDiffWindow(
                entry: entry,
                root: root,
                entries: status?.entries ?? [entry],
                scope: scope
            ))
        } else {
            selectedDiffRequest = GitFileDiffRequest(entry: entry, root: root)
        }
    }

    private func changedFileDescription(_ entry: GitEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(URL(fileURLWithPath: entry.path).lastPathComponent)
                .rbwmFont(size: 14)
                .lineLimit(1)
            Text(entry.path)
                .rbwmFont(size: 11)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    @MainActor
    private func refresh() async {
        refreshGitHubConnection()
        refreshGeneration &+= 1
        let requestGeneration = refreshGeneration
        guard let requestedFolder = folderURL?.standardizedFileURL else {
            clearGitState()
            lastLoadedFolderPath = nil
            isRefreshing = false
            return
        }

        resetForFolderTransition(to: requestedFolder)
        isRefreshing = true
        defer { finishRefresh(generation: requestGeneration) }

        do {
            let snapshot = try await loadGitSnapshot(for: requestedFolder)
            guard isCurrentRefresh(requestGeneration) else { return }
            publish(snapshot)
        } catch {
            guard isCurrentRefresh(requestGeneration) else { return }
            clearGitSnapshot(error: error.localizedDescription)
        }
    }

    private func resetForFolderTransition(to folder: URL) {
        guard lastLoadedFolderPath != folder.path else { return }
        // Never leave actions for the previous folder active while a new repository is resolving.
        lastLoadedFolderPath = folder.path
        clearGitSnapshot(error: nil)
        selectedDiffRequest = nil
        pendingTrackedDiscard = nil
        pendingUntrackedTrash = nil
    }

    private func clearGitState() {
        clearGitSnapshot(error: nil)
        selectedDiffRequest = nil
        pendingTrackedDiscard = nil
        pendingUntrackedTrash = nil
    }

    private func clearGitSnapshot(error: String?) {
        status = nil
        branches = []
        remotes = []
        errorMessage = error
    }

    private func finishRefresh(generation: Int) {
        if generation == refreshGeneration {
            isRefreshing = false
        }
    }

    @MainActor
    private func isCurrentRefresh(_ generation: Int) -> Bool {
        generation == refreshGeneration && !Task.isCancelled
    }

    private func loadGitSnapshot(for folder: URL) async throws -> GitPanelSnapshot {
        guard let updatedStatus = try await service.status(
            for: folder,
            overridePath: gitOverridePath
        ) else {
            return GitPanelSnapshot(status: nil, branches: [], remotes: [])
        }

        async let fetchedBranches = service.branches(
            in: updatedStatus.root,
            overridePath: gitOverridePath
        )
        async let fetchedRemotes = service.remotes(
            in: updatedStatus.root,
            overridePath: gitOverridePath
        )
        let (branches, remotes) = try await (fetchedBranches, fetchedRemotes)
        return GitPanelSnapshot(status: updatedStatus, branches: branches, remotes: remotes)
    }

    private func publish(_ snapshot: GitPanelSnapshot) {
        status = snapshot.status
        branches = snapshot.branches
        remotes = snapshot.remotes
        // A nil status is a normal folder, not a Git status failure.
        errorMessage = nil
        NotificationCenter.default.post(name: .rbwmGitStatusChanged, object: nil)
    }

    private func refreshGitHubConnection() {
        do {
            githubConnection = try GitHubCredentialStore.currentConnection()
            githubConnectionError = nil
        } catch {
            githubConnection = nil
            githubConnectionError = error.localizedDescription
        }
    }

    @discardableResult
    private func perform(_ operation: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            try await operation()
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

private enum GitPanelSection: String, CaseIterable, Hashable, Identifiable {
    case changes
    case branches
    case history
    case myRepo

    var id: Self { self }

    var title: String {
        switch self {
        case .changes: "Changes"
        case .branches: "Branches"
        case .history: "History"
        case .myRepo: "My Repo"
        }
    }
}

private struct GitFileDiffRequest: Identifiable {
    let entry: GitEntry
    let root: URL

    var id: String { entry.id }
    var scope: GitDiffScope {
        entry.worktree == nil && entry.index != nil ? .staged : .unstaged
    }
}

private struct GitPanelSnapshot {
    let status: GitStatus?
    let branches: [GitBranch]
    let remotes: [String]
}

#if DEBUG
#Preview {
    GitPanel(folderURL: PreviewFixtures.folderURL).frame(width: 340, height: 520)
}
#endif
