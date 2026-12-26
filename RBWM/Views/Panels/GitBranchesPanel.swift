import SwiftUI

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
    private let service = GitService()

    private var localBranches: [GitBranch] {
        branches.filter { !$0.isRemote }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var remoteBranches: [GitBranch] {
        branches.filter(\.isRemote).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
                .help(remotes.isEmpty ? "No remotes are configured." : "Fetch branches from all remotes.")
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
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.automatic)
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
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.searchAddressBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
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

    var id: String {
        switch self {
        case .bring(let branch): "bring-\(branch.id)"
        case .rename(let branch): "rename-\(branch.id)"
        case .upstream(let branch): "upstream-\(branch.id)"
        }
    }
}

private enum UpstreamSetupSelection {
    case existing(String)
    case createMatching(remote: String)
}

private struct BringBranchesSheet: View {
    let target: GitBranch
    let branches: [GitBranch]
    @Binding var isWorking: Bool
    @Binding var errorMessage: String?
    let onBring: ([GitBranch]) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var selectedBranchIDs: Set<String> = []

    private var orderedBranches: [GitBranch] {
        branches.sorted {
            if $0.isRemote != $1.isRemote { return !$0.isRemote }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Bring changes into \(target.name)")
                    .font(.headline)
                Text("Select one or more local or remote branches to merge into the target.")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            List(orderedBranches) { branch in
                Toggle(isOn: selection(for: branch)) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(branch.name).lineLimit(1).truncationMode(.middle)
                            if branch.isRemote {
                                Text("Remote").font(.caption2).foregroundStyle(Color.textSecondary)
                            }
                        }
                        if !branch.subject.isEmpty {
                            Text(branch.subject).font(.caption2).foregroundStyle(Color.textSecondary).lineLimit(1)
                        }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(isWorking)
            }
            .listStyle(.plain)
            .frame(minHeight: 180, maxHeight: 300)
            Text(
                "Remote branches are fetched first. Bring requires a clean working tree and leaves the target checked out. "
                    + "If a merge conflicts, earlier successful merges remain and the operation stops."
            )
                .font(.caption2)
                .foregroundStyle(Color.textSecondary)
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isWorking)
                Spacer()
                Button("Bring \(selectedBranchIDs.count) Branches") {
                    let selected = orderedBranches.filter { selectedBranchIDs.contains($0.id) }
                    Task {
                        if await onBring(selected) { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedBranchIDs.isEmpty || isWorking)
            }
        }
        .padding(16)
        .frame(width: 420, height: 500)
    }

    private func selection(for branch: GitBranch) -> Binding<Bool> {
        Binding(
            get: { selectedBranchIDs.contains(branch.id) },
            set: { isSelected in
                if isSelected {
                    selectedBranchIDs.insert(branch.id)
                } else {
                    selectedBranchIDs.remove(branch.id)
                }
            }
        )
    }
}

private struct RenameBranchSheet: View {
    let branch: GitBranch
    @Binding var isWorking: Bool
    @Binding var errorMessage: String?
    let onRename: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(
        branch: GitBranch,
        isWorking: Binding<Bool>,
        errorMessage: Binding<String?>,
        onRename: @escaping (String) async -> Bool
    ) {
        self.branch = branch
        _isWorking = isWorking
        _errorMessage = errorMessage
        self.onRename = onRename
        _name = State(initialValue: branch.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename \(branch.name)").font(.headline)
            TextField("New branch name", text: $name)
                .textFieldStyle(.roundedBorder)
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isWorking)
                Spacer()
                Button("Rename") {
                    Task {
                        if await onRename(name.trimmingCharacters(in: .whitespacesAndNewlines)) { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}

private struct SetUpstreamSheet: View {
    let branch: GitBranch
    let options: [String]
    let remotes: [String]
    @Binding var isWorking: Bool
    @Binding var errorMessage: String?
    let onSetUpstream: (UpstreamSetupSelection) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var upstream: String
    @State private var remote: String
    @State private var createMatchingBranch: Bool

    private var matchingUpstreams: [String] {
        options.filter { upstream in
            guard let remote = remotes.sorted(by: { $0.count > $1.count })
                .first(where: { upstream.hasPrefix($0 + "/") }) else {
                return false
            }
            return upstream == "\(remote)/\(branch.name)"
        }
    }

    init(
        branch: GitBranch,
        options: [String],
        remotes: [String],
        isWorking: Binding<Bool>,
        errorMessage: Binding<String?>,
        onSetUpstream: @escaping (UpstreamSetupSelection) async -> Bool
    ) {
        self.branch = branch
        self.options = options
        self.remotes = remotes
        _isWorking = isWorking
        _errorMessage = errorMessage
        self.onSetUpstream = onSetUpstream
        let matching = options.filter { option in
            remotes.sorted(by: { $0.count > $1.count })
                .contains { option == "\($0)/\(branch.name)" }
        }
        let initialUpstream = branch.upstream.flatMap { options.contains($0) ? $0 : nil }
            ?? matching.first
            ?? options.first
            ?? ""
        _upstream = State(initialValue: initialUpstream)
        _remote = State(initialValue: remotes.first ?? "")
        _createMatchingBranch = State(initialValue: matching.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set upstream for \(branch.name)").font(.headline)
            if matchingUpstreams.isEmpty {
                Toggle("Use matching remote branch, create if missing", isOn: $createMatchingBranch)
                    .toggleStyle(.checkbox)
            }
            if createMatchingBranch {
                if remotes.isEmpty {
                    Text("Add a remote before creating a matching upstream branch.")
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                } else {
                    Picker("Remote", selection: $remote) {
                        ForEach(remotes, id: \.self) { Text($0).tag($0) }
                    }
                    Text(
                        "Checks \(remote) first. If \(branch.name) exists, it sets that branch as upstream; "
                            + "otherwise it pushes to create it."
                    )
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
            } else if options.isEmpty {
                Text("No remote branches are available. Fetch a remote or create a matching branch.")
                    .font(.callout)
                    .foregroundStyle(Color.textSecondary)
            } else {
                Picker("Remote branch", selection: $upstream) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isWorking)
                Spacer()
                Button(createMatchingBranch ? "Set Matching Upstream" : "Set Upstream") {
                    let selection: UpstreamSetupSelection = createMatchingBranch
                        ? .createMatching(remote: remote)
                        : .existing(upstream)
                    Task {
                        if await onSetUpstream(selection) { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || (createMatchingBranch ? remotes.isEmpty : options.isEmpty))
            }
        }
        .padding(18)
        .frame(width: 380)
    }
}
