import AppKit
import SwiftUI

/// Repository status and conservative Git actions. Discard never invokes `git clean`.
struct GitPanel: View {
    let folderURL: URL?

    @State private var status: GitStatus?
    @State private var errorMessage: String?
    @State private var commitMessage = ""
    @State private var isBusy = false
    @State private var pendingTrackedDiscard: GitEntry?
    @State private var pendingUntrackedTrash: GitEntry?
    @Environment(\.undoManager) private var undoManager
    private let service = GitService()

    private var gitOverridePath: String? {
        UserDefaults.standard.string(forKey: "rbwm.gitPathOverride")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Git").font(.headline)
                Spacer()
                Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Refresh Git status")
            }
            if let status {
                HStack(spacing: 6) {
                    Image(systemName: status.pillState == .conflicts ? "exclamationmark.triangle.fill" : "arrow.triangle.branch")
                    Text(status.branch ?? status.shortHead ?? "Detached HEAD")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                Text("\(status.entries.count) working-tree changes · ↑\(status.ahead) ↓\(status.behind)")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                if let upstream = status.upstream {
                    Text("Tracking \(upstream)").font(.caption2).foregroundStyle(Color.textSecondary)
                } else {
                    Text("No upstream branch configured").font(.caption2).foregroundStyle(Color.textSecondary)
                }
                Divider()
                if status.entries.isEmpty {
                    ContentUnavailableView(
                        status.ahead > 0 ? "Working tree clean · commits to push" : "Working tree clean",
                        systemImage: status.ahead > 0 ? "arrow.up.circle" : "checkmark.circle",
                        description: Text(status.ahead > 0
                            ? "Your local branch has commits that have not been pushed."
                            : "No staged, modified or untracked files.")
                    )
                } else {
                    List(status.entries) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: entry.path).lastPathComponent)
                                    .font(.callout).lineLimit(1)
                                Text(entry.path).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if entry.isUntracked || entry.worktree != nil {
                                Button("Stage") { Task { _ = await perform { try await service.stage(entry.path, in: status.root, overridePath: gitOverridePath) } } }
                                    .buttonStyle(.borderless)
                                    .disabled(isBusy)
                            }
                            if entry.index != nil {
                                Button("Unstage") { Task { _ = await perform { try await service.unstage(entry.path, in: status.root, overridePath: gitOverridePath) } } }
                                    .buttonStyle(.borderless)
                                    .disabled(isBusy)
                            }
                            Menu {
                                if entry.isUntracked {
                                    Button("Move untracked file to Bin…", role: .destructive) {
                                        pendingUntrackedTrash = entry
                                    }
                                } else if entry.worktree != nil {
                                    Button("Discard unstaged changes…", role: .destructive) {
                                        pendingTrackedDiscard = entry
                                    }
                                }
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([status.root.appendingPathComponent(entry.path)])
                                }
                                Button("Copy Relative Path") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(entry.path, forType: .string)
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .accessibilityLabel("Actions for \(entry.path)")
                        }
                        .padding(.vertical, 3)
                    }
                    .listStyle(.plain)
                }
                TextField("Commit message", text: $commitMessage)
                    .textFieldStyle(.roundedBorder)
                Button("Commit staged changes") {
                    Task {
                        if await perform({ try await service.commit(commitMessage, in: status.root, overridePath: gitOverridePath) }) {
                            commitMessage = ""
                        }
                    }
                }
                .disabled(commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || !status.entries.contains(where: { $0.index != nil }) || isBusy)
                HStack {
                    Button("Pull --ff-only") { Task { _ = await perform { try await service.pullFastForward(in: status.root, overridePath: gitOverridePath) } } }
                        .disabled(status.upstream == nil || isBusy)
                    Button("Push") { Task { _ = await perform { try await service.push(in: status.root, overridePath: gitOverridePath) } } }
                        .disabled(status.upstream == nil || status.ahead == 0 || isBusy)
                }
            } else if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("No Git repository", systemImage: "arrow.triangle.branch", description: Text("Open a folder inside a Git repository to inspect its status."))
            }
            if let errorMessage, status != nil {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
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
                Task { _ = await perform { try await service.discardTrackedChanges(entry.path, in: status.root, overridePath: gitOverridePath) } }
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
                            FileUndoCoordinator.shared.register(undo, with: undoManager)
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
        .onReceive(NotificationCenter.default.publisher(for: .rbwmGitSettingsChanged)) { _ in
            Task { await refresh() }
        }
    }

    private func refresh() async {
        guard let folderURL else { status = nil; return }
        do {
            status = try await service.status(for: folderURL, overridePath: gitOverridePath)
            errorMessage = status == nil ? "This folder is not inside a Git repository." : nil
            NotificationCenter.default.post(name: .rbwmGitStatusChanged, object: nil)
        } catch {
            status = nil
            errorMessage = error.localizedDescription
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

#if DEBUG
#Preview {
    GitPanel(folderURL: PreviewFixtures.folderURL).frame(width: 340, height: 520)
}
#endif
