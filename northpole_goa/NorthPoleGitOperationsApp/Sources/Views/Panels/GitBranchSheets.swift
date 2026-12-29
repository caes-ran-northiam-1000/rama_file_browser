import SwiftUI

enum UpstreamSetupSelection {
    case existing(String)
    case createMatching(remote: String)
}

struct BringBranchesSheet: View {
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
                    .rbwmFont(size: 17, weight: .semibold)
                Text("Select one or more local or remote branches to merge into the target.")
                    .rbwmFont(size: 12)
                    .foregroundStyle(Color.textSecondary)
            }
            List(orderedBranches) { branch in
                Toggle(isOn: selection(for: branch)) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(branch.name).lineLimit(1).truncationMode(.middle)
                            if branch.isRemote {
                                Text("Remote").rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                            }
                        }
                        if !branch.subject.isEmpty {
                            Text(branch.subject).rbwmFont(size: 11).foregroundStyle(Color.textSecondary).lineLimit(1)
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
                .rbwmFont(size: 11)
                .foregroundStyle(Color.textSecondary)
            if let errorMessage {
                Text(errorMessage).rbwmFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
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

struct RenameBranchSheet: View {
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
            Text("Rename \(branch.name)").rbwmFont(size: 17, weight: .semibold)
            TextField("New branch name", text: $name)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            if let errorMessage {
                Text(errorMessage).rbwmFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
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

struct CreateRemoteBranchSheet: View {
    let remotes: [String]
    @Binding var isWorking: Bool
    @Binding var errorMessage: String?
    let onCreate: (String, String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var startPoint: String
    @State private var remote: String

    init(
        remotes: [String],
        startPoint: String,
        isWorking: Binding<Bool>,
        errorMessage: Binding<String?>,
        onCreate: @escaping (String, String, String) async -> Bool
    ) {
        self.remotes = remotes
        _isWorking = isWorking
        _errorMessage = errorMessage
        self.onCreate = onCreate
        _startPoint = State(initialValue: startPoint)
        _remote = State(initialValue: remotes.first ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create remote branch").rbwmFont(size: 17, weight: .semibold)
            Picker("Remote", selection: $remote) {
                ForEach(remotes, id: \.self) { Text($0).tag($0) }
            }
            TextField("Branch name", text: $name)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            TextField("Start point (branch or commit)", text: $startPoint)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            Text("Creates the branch on \(remote) without changing your checked-out branch.")
                .rbwmFont(size: 12)
                .foregroundStyle(Color.textSecondary)
            if let errorMessage {
                Text(errorMessage).rbwmFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isWorking)
                Spacer()
                Button("Create Remote Branch") {
                    Task {
                        if await onCreate(
                            name.trimmingCharacters(in: .whitespacesAndNewlines),
                            startPoint.trimmingCharacters(in: .whitespacesAndNewlines),
                            remote
                        ) {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    isWorking
                        || remotes.isEmpty
                        || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || startPoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .padding(18)
        .frame(width: 380)
    }
}

struct RenameRemoteBranchSheet: View {
    let remote: String
    let branchName: String
    @Binding var isWorking: Bool
    @Binding var errorMessage: String?
    let onRename: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var newName: String

    init(
        remote: String,
        branchName: String,
        isWorking: Binding<Bool>,
        errorMessage: Binding<String?>,
        onRename: @escaping (String) async -> Bool
    ) {
        self.remote = remote
        self.branchName = branchName
        _isWorking = isWorking
        _errorMessage = errorMessage
        self.onRename = onRename
        _newName = State(initialValue: branchName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename \(remote)/\(branchName)").rbwmFont(size: 17, weight: .semibold)
            TextField("New branch name", text: $newName)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            Text(
                "The remote change is atomic: it creates the new branch and removes the old one together. "
                    + "Local branches tracking this remote branch will be updated."
            )
                .rbwmFont(size: 12)
                .foregroundStyle(Color.textSecondary)
            if let errorMessage {
                Text(errorMessage).rbwmFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isWorking)
                Spacer()
                Button("Rename Remote Branch") {
                    Task {
                        if await onRename(newName.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    isWorking
                        || newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || newName.trimmingCharacters(in: .whitespacesAndNewlines) == branchName
                )
            }
        }
        .padding(18)
        .frame(width: 420)
    }
}

struct SetUpstreamSheet: View {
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
            Text("Set upstream for \(branch.name)").rbwmFont(size: 17, weight: .semibold)
            if matchingUpstreams.isEmpty {
                Toggle("Use matching remote branch, create if missing", isOn: $createMatchingBranch)
                    .toggleStyle(.checkbox)
            }
            if createMatchingBranch {
                if remotes.isEmpty {
                    Text("Add a remote before creating a matching upstream branch.")
                        .rbwmFont(size: 14)
                        .foregroundStyle(Color.textSecondary)
                } else {
                    Picker("Remote", selection: $remote) {
                        ForEach(remotes, id: \.self) { Text($0).tag($0) }
                    }
                    Text(
                        "Checks \(remote) first. If \(branch.name) exists, it sets that branch as upstream; "
                            + "otherwise it pushes to create it."
                    )
                        .rbwmFont(size: 12)
                        .foregroundStyle(Color.textSecondary)
                }
            } else if options.isEmpty {
                Text("No remote branches are available. Fetch a remote or create a matching branch.")
                    .rbwmFont(size: 14)
                    .foregroundStyle(Color.textSecondary)
            } else {
                Picker("Remote branch", selection: $upstream) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            if let errorMessage {
                Text(errorMessage).rbwmFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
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
