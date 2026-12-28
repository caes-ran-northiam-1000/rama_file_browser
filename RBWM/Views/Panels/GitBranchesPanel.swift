import AppKit
import SwiftUI

// swiftlint:disable:next type_body_length
struct GitBranchesPanel: View {
    let status: GitStatus
    let branches: [GitBranch]
    let remotes: [String]
    let githubConnection: GitHubConnection?
    let githubConnectionError: String?
    let gitOverridePath: String?
    let onRefresh: () async -> Void

    @State private var branchName = ""
    @State private var startPoint = "HEAD"
    @State private var switchToNewBranch = true
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var activeSheet: BranchSheet?
    @State private var pendingDelete: GitBranch?
    @State private var pendingRemoteDelete: GitBranch?
    @State private var comparisonsByBranch: [String: [GitBranchComparison]] = [:]
    @State private var expandedComparisonIDs = Set<String>()
    @State private var comparisonErrors: [String: String] = [:]
    @State private var loadingComparisonIDs: Set<String> = []
    @State private var comparisonRequestIDs: [String: UUID] = [:]
    @State private var worktrees: [GitWorktree] = []
    @State private var worktreePath = ""
    @State private var worktreeBranch = ""
    @State private var pendingWorktreeRemoval: GitWorktree?
    @State private var githubRepositoryStatus: GitHubRepositoryStatus?
    @State private var githubStatusError: String?
    @State private var isLoadingGitHubStatus = false
    @State private var githubStatusRequestID = UUID()
    private let service = GitService()
    private let worktreeService = GitWorktreeService()

    private var localBranches: [GitBranch] {
        branches.filter { !$0.isRemote }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var remoteBranches: [GitBranch] {
        branches.filter(\.isRemote).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var localBranchComparisonKey: [String] {
        [status.root.standardizedFileURL.path, gitOverridePath ?? ""]
            + localBranches.flatMap { [$0.id, $0.objectID] }
    }

    private var hasWorkingChanges: Bool { !status.entries.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Branches").font(.subheadline.weight(.semibold))
                    Text("\(localBranches.count) local · \(remoteBranches.count) remote")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 4)
                Button {
                    run { try await service.fetchAll(in: status.root, overridePath: gitOverridePath) }
                } label: {
                    Label("Fetch All", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(isWorking || remotes.isEmpty)
                .help(
                    remotes.isEmpty
                        ? "No remotes are configured."
                        : "Fetch branches from all remotes and remove stale remote-tracking branches."
                )
                headerPushControl
            }

            if let githubConnectionError {
                Text("GitHub account status unavailable: \(githubConnectionError)")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if let accountLogin = githubConnection?.accountLogin {
                Label("GitHub connected as @\(accountLogin)", systemImage: "person.crop.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
            } else if githubConnection != nil {
                Label(
                    "GitHub connected · reconnect in Settings to identify account",
                    systemImage: "person.crop.circle"
                )
                .font(.caption2)
                .foregroundStyle(Color.textSecondary)
            } else {
                Label("GitHub not connected", systemImage: "person.crop.circle")
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    createBranchCard

                    if localBranches.isEmpty {
                        ContentUnavailableView("No local branches", systemImage: "arrow.triangle.branch")
                    } else {
                        branchSection("Local branches", count: localBranches.count)
                        ForEach(localBranches) { branch in
                            localBranchCard(branch)
                        }
                    }
                    if !remoteBranches.isEmpty {
                        branchSection("Remote branches", count: remoteBranches.count)
                        ForEach(remoteBranches) { branch in
                            remoteBranchCard(branch)
                        }
                    }
                    worktreesSection
                    githubStatusSection
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.automatic)
        }
        .task(id: status.root.standardizedFileURL.path) {
            await refreshWorktrees()
        }
        .onChange(of: localBranchComparisonKey) { _, _ in
            resetBranchComparisonSnapshots()
        }
        .onDisappear {
            comparisonRequestIDs.removeAll()
            loadingComparisonIDs.removeAll()
            githubStatusRequestID = UUID()
            isLoadingGitHubStatus = false
        }
        .onChange(of: status.branch) { _, _ in
            invalidateGitHubStatusRequest()
        }
        .onChange(of: status.root.standardizedFileURL.path) { _, _ in
            invalidateGitHubStatusRequest()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .bring(let target):
                BringBranchesSheet(
                    target: target,
                    branches: branches.filter { $0.id != target.id },
                    isWorking: $isWorking,
                    errorMessage: $errorMessage
                ) { sources in
                    await perform {
                        try await service.bringBranches(
                            sources,
                            into: target,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                }
            case .rename(let branch):
                RenameBranchSheet(
                    branch: branch,
                    isWorking: $isWorking,
                    errorMessage: $errorMessage
                ) { newName in
                    await perform {
                        try await service.renameBranch(
                            branch.name,
                            to: newName,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                }
            case .upstream(let branch):
                SetUpstreamSheet(
                    branch: branch,
                    options: remoteBranches.map(\.name),
                    remotes: remotes,
                    isWorking: $isWorking,
                    errorMessage: $errorMessage
                ) { selection in
                    await perform {
                        switch selection {
                        case .existing(let upstream):
                            try await service.setUpstream(
                                for: branch.name,
                                to: upstream,
                                in: status.root,
                                overridePath: gitOverridePath
                            )
                        case .createMatching(let remote):
                            try await service.setUpstreamOrPublishMatchingBranch(
                                branch.name,
                                to: remote,
                                in: status.root,
                                overridePath: gitOverridePath
                            )
                        }
                    }
                }
            case .createRemote:
                CreateRemoteBranchSheet(
                    remotes: remotes,
                    startPoint: status.branch ?? status.shortHead ?? "HEAD",
                    isWorking: $isWorking,
                    errorMessage: $errorMessage
                ) { name, startPoint, remote in
                    await perform {
                        try await service.createRemoteBranch(
                            name,
                            from: startPoint,
                            on: remote,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                }
            case .renameRemote(_, let remote, let name):
                RenameRemoteBranchSheet(
                    remote: remote,
                    branchName: name,
                    isWorking: $isWorking,
                    errorMessage: $errorMessage
                ) { newName in
                    await perform {
                        try await service.renameRemoteBranch(
                            name,
                            to: newName,
                            on: remote,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                }
            }
        }
        .confirmationDialog(
            "Delete local branch \(pendingDelete?.name ?? "")?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Branch", role: .destructive) {
                guard let branch = pendingDelete else { return }
                pendingDelete = nil
                run { try await service.deleteBranch(branch.name, in: status.root, overridePath: gitOverridePath) }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Git will refuse to delete a branch that has unmerged commits. The branch will not be force-deleted.")
        }
        .confirmationDialog(
            "Delete remote branch \(pendingRemoteDelete?.name ?? "")?",
            isPresented: Binding(
                get: { pendingRemoteDelete != nil },
                set: { if !$0 { pendingRemoteDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Remote Branch", role: .destructive) {
                guard let branch = pendingRemoteDelete,
                      let location = remoteBranchLocation(for: branch) else {
                    pendingRemoteDelete = nil
                    return
                }
                pendingRemoteDelete = nil
                run {
                    try await service.deleteRemoteBranch(
                        location.name,
                        from: location.remote,
                        in: status.root,
                        overridePath: gitOverridePath
                    )
                }
            }
            Button("Cancel", role: .cancel) { pendingRemoteDelete = nil }
        } message: {
            Text("This deletes the branch from the remote for everyone. Local branches and commits are not deleted.")
        }
        .confirmationDialog(
            "Remove worktree at \(pendingWorktreeRemoval?.path.path ?? "")?",
            isPresented: Binding(
                get: { pendingWorktreeRemoval != nil },
                set: { if !$0 { pendingWorktreeRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Worktree", role: .destructive) {
                guard let worktree = pendingWorktreeRemoval else { return }
                pendingWorktreeRemoval = nil
                run {
                    try await worktreeService.remove(
                        at: worktree.path,
                        activeWorktree: status.root,
                        in: status.root,
                        overridePath: gitOverridePath
                    )
                    worktrees = try await worktreeService.list(in: status.root, overridePath: gitOverridePath)
                }
            }
            Button("Cancel", role: .cancel) { pendingWorktreeRemoval = nil }
        } message: {
            Text("Removal is non-forced. The active worktree and every worktree with uncommitted changes are protected.")
        }
    }

    private var worktreesSection: some View {
        GitWorktreesSection(
            worktrees: worktrees,
            activePath: status.root,
            isWorking: isWorking,
            path: $worktreePath,
            branch: $worktreeBranch,
            onOpen: { NSWorkspace.shared.open($0.path) },
            onRemove: { pendingWorktreeRemoval = $0 },
            onCreate: createWorktree
        )
    }

    private var githubStatusSection: some View {
        GitHubStatusSection(
            repositoryStatus: githubRepositoryStatus,
            errorMessage: githubStatusError,
            isLoading: isLoadingGitHubStatus,
            canRefresh: status.branch != nil,
            onRefresh: refreshGitHubStatus
        )
    }

    private func createWorktree() {
        let path = worktreePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = worktreeBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, !branch.isEmpty else { return }
        run {
            try await worktreeService.addNewBranch(
                at: URL(fileURLWithPath: path, isDirectory: true),
                branch: branch,
                in: status.root,
                overridePath: gitOverridePath
            )
            worktrees = try await worktreeService.list(in: status.root, overridePath: gitOverridePath)
            worktreePath = ""
            worktreeBranch = ""
        }
    }

    @MainActor
    private func refreshWorktrees() async {
        let requestedRoot = status.root.standardizedFileURL
        do {
            let updatedWorktrees = try await worktreeService.list(
                in: requestedRoot,
                overridePath: gitOverridePath
            )
            guard !Task.isCancelled, status.root.standardizedFileURL == requestedRoot else { return }
            worktrees = updatedWorktrees
        } catch {
            guard !Task.isCancelled, status.root.standardizedFileURL == requestedRoot else { return }
            errorMessage = error.localizedDescription
            worktrees = []
        }
    }

    private func invalidateGitHubStatusRequest() {
        githubStatusRequestID = UUID()
        isLoadingGitHubStatus = false
        githubRepositoryStatus = nil
        githubStatusError = nil
    }

    private func refreshGitHubStatus() {
        guard let branch = status.branch else {
            invalidateGitHubStatusRequest()
            return
        }
        let requestedRoot = status.root.standardizedFileURL
        let requestID = UUID()
        githubStatusRequestID = requestID
        isLoadingGitHubStatus = true
        githubStatusError = nil
        githubRepositoryStatus = nil

        Task {
            defer {
                if githubStatusRequestID == requestID {
                    isLoadingGitHubStatus = false
                }
            }
            do {
                let remote = try await service.runGitOutput(
                    ["remote", "get-url", "origin"],
                    in: requestedRoot,
                    overridePath: gitOverridePath
                )
                guard githubStatusRequestID == requestID,
                      !Task.isCancelled,
                      status.root.standardizedFileURL == requestedRoot,
                      status.branch == branch else { return }
                let result = try await GitHubStatusService().lookup(
                    remoteURL: remote.trimmingCharacters(in: .whitespacesAndNewlines),
                    branch: branch
                )
                guard githubStatusRequestID == requestID,
                      !Task.isCancelled,
                      status.root.standardizedFileURL == requestedRoot,
                      status.branch == branch else { return }
                githubRepositoryStatus = result
                githubStatusError = nil
            } catch {
                guard githubStatusRequestID == requestID,
                      !Task.isCancelled,
                      status.root.standardizedFileURL == requestedRoot,
                      status.branch == branch else { return }
                githubStatusError = error.localizedDescription
            }
        }
    }

    private var createBranchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Create branch", systemImage: "plus")
                .font(.caption.weight(.semibold))
            TextField("Branch name", text: $branchName)
                .textFieldStyle(.roundedBorder)
            TextField("Start point (default: HEAD)", text: $startPoint)
                .textFieldStyle(.roundedBorder)
            Toggle("Switch to new branch", isOn: $switchToNewBranch)
                .toggleStyle(.checkbox)
                .font(.caption)
            if switchToNewBranch && hasWorkingChanges {
                Text("Commit or stash your changes before switching to the new branch.")
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
            }
            Button("Create branch") {
                let name = branchName.trimmingCharacters(in: .whitespacesAndNewlines)
                let point = startPoint.trimmingCharacters(in: .whitespacesAndNewlines)
                run {
                    try await service.createBranch(
                        name,
                        from: point.isEmpty ? "HEAD" : point,
                        checkout: switchToNewBranch,
                        in: status.root,
                        overridePath: gitOverridePath
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                isWorking
                    || branchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (switchToNewBranch && hasWorkingChanges)
            )
            Button("Create remote branch…") {
                activeSheet = .createRemote
            }
            .buttonStyle(.borderless)
            .disabled(isWorking || remotes.isEmpty)
            .help(remotes.isEmpty ? "Add a remote before creating a remote branch." : "Publish a new remote branch from a branch or commit.")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var headerPushControl: some View {
        if let currentBranch = localBranches.first(where: { $0.name == status.branch }) {
            if let upstream = currentBranch.upstream {
                if let destination = upstreamDestination(for: upstream) {
                    Button {
                        run {
                            try await service.pushBranch(
                                currentBranch.name,
                                to: destination.remote,
                                as: destination.branch,
                                in: status.root,
                                overridePath: gitOverridePath
                            )
                        }
                    } label: {
                        Label("Push", systemImage: "arrow.up")
                    }
                    .buttonStyle(.borderless)
                    .disabled(isWorking || status.ahead == 0)
                } else {
                    Label("Upstream unavailable", systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                }
            } else if !remotes.isEmpty {
                Menu {
                    ForEach(remotes, id: \.self) { remote in
                        Button(remote) {
                            run {
                                try await service.publishBranch(
                                    to: remote,
                                    in: status.root,
                                    overridePath: gitOverridePath
                                )
                            }
                        }
                        .disabled(isWorking || status.branch == nil || status.shortHead == nil)
                    }
                } label: {
                    Label("Publish", systemImage: "arrow.up")
                }
                .menuStyle(.borderlessButton)
            }
        }
    }

    private func branchSection(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.caption.weight(.semibold))
            Text("\(count)").font(.caption2).foregroundStyle(Color.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private func localBranchCard(_ branch: GitBranch) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            branchCardHeading(branch)
            if !branch.subject.isEmpty { branchSubject(branch) }
            branchTrackingSummary(branch)
            comparisonDisclosure(branch)
            branchCardControls(branch)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.searchAddressBackground.opacity(branch.isCurrent ? 1 : 0.72),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            if branch.isCurrent {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.themeAccent.opacity(0.45), lineWidth: 1)
            }
        }
        .rbwmSurfaceMotion()
    }

    private func comparisonDisclosure(_ branch: GitBranch) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { expandedComparisonIDs.contains(branch.id) },
            set: { expanded in
                if expanded {
                    expandedComparisonIDs.insert(branch.id)
                    startLocalBranchComparisons(for: branch)
                } else {
                    expandedComparisonIDs.remove(branch.id)
                    comparisonRequestIDs[branch.id] = nil
                    loadingComparisonIDs.remove(branch.id)
                }
            }
        )) {
            localBranchComparisons(branch)
        } label: {
            Label("Compare with local branches", systemImage: "arrow.left.arrow.right")
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.textSecondary)
        }
        .tint(Color.themeAccent)
    }

    private func branchCardHeading(_ branch: GitBranch) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(Color.themeAccent)
            Text(branch.name)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            if branch.isCurrent {
                Text("Current")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.themeAccent.opacity(0.15), in: Capsule())
            }
            branchActions(branch)
        }
    }

    private func branchSubject(_ branch: GitBranch) -> some View {
        Text(branch.subject)
            .font(.caption)
            .foregroundStyle(Color.textSecondary)
            .lineLimit(1)
    }

    private func branchTrackingSummary(_ branch: GitBranch) -> some View {
        HStack(spacing: 6) {
            Text(branch.upstream ?? "No upstream")
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            if branch.upstream != nil {
                Text("↑\(branch.ahead) ↓\(branch.behind)")
                    .monospacedDigit()
            }
        }
        .font(.caption2)
        .foregroundStyle(Color.textSecondary)
    }

    private func localBranchComparisons(_ branch: GitBranch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if loadingComparisonIDs.contains(branch.id) {
                ProgressView("Comparing branches…")
                    .controlSize(.small)
                    .font(.caption2)
            } else if let error = comparisonErrors[branch.id] {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if let comparisons = comparisonsByBranch[branch.id], comparisons.isEmpty {
                Text("No other local branches to compare.")
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
            } else {
                ForEach(comparisonsByBranch[branch.id] ?? []) { comparison in
                    HStack(spacing: 6) {
                        Text("vs \(comparison.branchName)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 2)
                        Text("↑\(comparison.ahead) ahead · ↓\(comparison.behind) behind")
                            .monospacedDigit()
                    }
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
                }
            }
        }
        .padding(.leading, 20)
    }

    private func startLocalBranchComparisons(for branch: GitBranch) {
        guard expandedComparisonIDs.contains(branch.id) else { return }
        let requestID = UUID()
        comparisonRequestIDs[branch.id] = requestID
        loadingComparisonIDs.insert(branch.id)
        comparisonErrors[branch.id] = nil
        Task { await loadLocalBranchComparisons(for: branch, requestID: requestID) }
    }

    private func resetBranchComparisonSnapshots() {
        comparisonRequestIDs.removeAll()
        loadingComparisonIDs.removeAll()
        comparisonsByBranch.removeAll()
        comparisonErrors.removeAll()
        for branch in localBranches where expandedComparisonIDs.contains(branch.id) {
            startLocalBranchComparisons(for: branch)
        }
    }

    private func loadLocalBranchComparisons(for branch: GitBranch, requestID: UUID) async {
        guard expandedComparisonIDs.contains(branch.id),
              comparisonRequestIDs[branch.id] == requestID else { return }
        let requestKey = localBranchComparisonKey
        defer {
            if comparisonRequestIDs[branch.id] == requestID {
                loadingComparisonIDs.remove(branch.id)
                comparisonRequestIDs[branch.id] = nil
            }
        }
        do {
            var comparisons: [GitBranchComparison] = []
            for other in localBranches where other.id != branch.id {
                try Task.checkCancellation()
                guard expandedComparisonIDs.contains(branch.id),
                      comparisonRequestIDs[branch.id] == requestID,
                      localBranchComparisonKey == requestKey else { return }
                let comparison = try await service.compareBranch(
                    branch,
                    to: other,
                    in: status.root,
                    overridePath: gitOverridePath
                )
                guard expandedComparisonIDs.contains(branch.id),
                      comparisonRequestIDs[branch.id] == requestID,
                      localBranchComparisonKey == requestKey else { return }
                comparisons.append(comparison)
            }
            guard !Task.isCancelled,
                  expandedComparisonIDs.contains(branch.id),
                  comparisonRequestIDs[branch.id] == requestID,
                  localBranchComparisonKey == requestKey else { return }
            comparisonsByBranch[branch.id] = comparisons
            comparisonErrors[branch.id] = nil
        } catch is CancellationError {
            return
        } catch {
            guard expandedComparisonIDs.contains(branch.id),
                  comparisonRequestIDs[branch.id] == requestID,
                  localBranchComparisonKey == requestKey else { return }
            comparisonErrors[branch.id] = error.localizedDescription
        }
    }

    private func branchCardControls(_ branch: GitBranch) -> some View {
        HStack {
            if !branch.isCurrent {
                Button("Switch") {
                    run { try await service.checkoutBranch(branch.name, in: status.root, overridePath: gitOverridePath) }
                }
                .buttonStyle(.borderless)
                .disabled(isWorking || hasWorkingChanges)
                .help(hasWorkingChanges ? "Commit or stash changes before switching branches." : "Switch to this branch.")
            }
            Button {
                activeSheet = .bring(branch)
            } label: {
                Label("Bring", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(.borderless)
            .disabled(isWorking || hasWorkingChanges || branches.filter { $0.id != branch.id }.isEmpty)
            .help(hasWorkingChanges ? "Commit or stash changes before bringing branches." : "Merge selected branches into this branch.")
            Spacer()
        }
        .font(.caption)
    }

    private func remoteBranchCard(_ branch: GitBranch) -> some View {
        let localTrackingBranch = localBranches.first { $0.upstream == branch.name }
        return HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(Color.textSecondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(branch.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(branch.subject.isEmpty ? "Remote tracking branch" : branch.subject)
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            Button(localTrackingBranch == nil ? "Checkout" : "Switch") {
                if let localTrackingBranch {
                    run {
                        try await service.checkoutBranch(
                            localTrackingBranch.name,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                } else {
                    run {
                        try await service.checkoutRemoteBranch(
                            branch.name,
                            in: status.root,
                            overridePath: gitOverridePath
                        )
                    }
                }
            }
            .buttonStyle(.borderless)
            .disabled(isWorking || hasWorkingChanges)
            .help(hasWorkingChanges ? "Commit or stash changes before switching branches." : "Switch to or create a local tracking branch.")
            remoteBranchActions(branch)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.searchAddressBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
    }

    private func remoteBranchActions(_ branch: GitBranch) -> some View {
        Menu {
            if let location = remoteBranchLocation(for: branch) {
                Button("Rename…") {
                    activeSheet = .renameRemote(
                        branch: branch,
                        remote: location.remote,
                        name: location.name
                    )
                }
                .disabled(isWorking)
            }
            Button("Delete Remote Branch…", role: .destructive) {
                pendingRemoteDelete = branch
            }
            .disabled(isWorking)
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Remote actions for \(branch.name)")
    }

    private func remoteBranchLocation(for branch: GitBranch) -> (remote: String, name: String)? {
        guard branch.isRemote,
              let remote = remoteName(for: branch.name) else {
            return nil
        }
        return (remote, String(branch.name.dropFirst(remote.count + 1)))
    }

    private func branchActions(_ branch: GitBranch) -> some View {
        Menu { branchActionItems(branch) } label: {
            Image(systemName: "ellipsis")
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Actions for \(branch.name)")
    }

    @ViewBuilder
    private func branchActionItems(_ branch: GitBranch) -> some View {
        if !branch.isCurrent {
            Button("Switch") {
                run { try await service.checkoutBranch(branch.name, in: status.root, overridePath: gitOverridePath) }
            }
            .disabled(isWorking || hasWorkingChanges)
        }
        Button("Rename…") { activeSheet = .rename(branch) }
            .disabled(isWorking)
        Button("Set Upstream…") { activeSheet = .upstream(branch) }
            .disabled(isWorking || remotes.isEmpty)
        branchSynchronizationActions(branch)
        if !branch.isCurrent {
            Button("Merge into Current Branch") {
                run { try await service.mergeBranch(branch.fullName, in: status.root, overridePath: gitOverridePath) }
            }
            .disabled(isWorking || hasWorkingChanges)
            Divider()
            Button("Delete Branch…", role: .destructive) { pendingDelete = branch }
                .disabled(isWorking)
        }
    }

    @ViewBuilder
    private func branchSynchronizationActions(_ branch: GitBranch) -> some View {
        if let upstream = branch.upstream {
            Button("Push to Upstream") {
                guard let destination = upstreamDestination(for: upstream) else { return }
                run {
                    try await service.pushBranch(
                        branch.name,
                        to: destination.remote,
                        as: destination.branch,
                        in: status.root,
                        overridePath: gitOverridePath
                    )
                }
            }
            .disabled(isWorking || upstreamDestination(for: upstream) == nil)
            Button("Pull from Upstream") {
                run { try await service.pullFastForward(branch: branch, in: status.root, overridePath: gitOverridePath) }
            }
            .disabled(isWorking || hasWorkingChanges)
        } else if !remotes.isEmpty {
            Menu("Publish Branch") {
                ForEach(remotes, id: \.self) { remote in
                    Button(remote) {
                        run {
                            try await service.publishBranch(
                                branch.name,
                                to: remote,
                                in: status.root,
                                overridePath: gitOverridePath
                            )
                        }
                    }
                    .disabled(isWorking)
                }
            }
        }
    }

    private func remoteName(for upstream: String) -> String? {
        remotes.sorted { $0.count > $1.count }.first { upstream.hasPrefix($0 + "/") }
    }

    private func upstreamDestination(for upstream: String) -> (remote: String, branch: String)? {
        guard let remote = remoteName(for: upstream) else { return nil }
        let prefix = "\(remote)/"
        return (remote, String(upstream.dropFirst(prefix.count)))
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        Task { _ = await perform(operation) }
    }

    private func perform(_ operation: () async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await operation()
            await onRefresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            await onRefresh()
            return false
        }
    }
}

private enum BranchSheet: Identifiable {
    case bring(GitBranch)
    case rename(GitBranch)
    case upstream(GitBranch)
    case createRemote
    case renameRemote(branch: GitBranch, remote: String, name: String)

    var id: String {
        switch self {
        case .bring(let branch): "bring-\(branch.id)"
        case .rename(let branch): "rename-\(branch.id)"
        case .upstream(let branch): "upstream-\(branch.id)"
        case .createRemote: "create-remote"
        case .renameRemote(let branch, _, _): "rename-remote-\(branch.id)"
        }
    }
} // swiftlint:disable:this file_length
