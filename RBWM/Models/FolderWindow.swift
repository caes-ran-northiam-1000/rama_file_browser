import Foundation

/// Window value type for opening folders in new windows.
/// The UUID allows opening the same folder in multiple windows.
struct FolderWindow: Hashable, Codable {
    let url: URL
    var id = UUID()
}

/// A detached browser tab, including its navigation history and view settings.
struct DetachedTabWindow: Codable, Hashable, Identifiable {
    let id: UUID
    let snapshot: TabSnapshot

    init(id: UUID = UUID(), snapshot: TabSnapshot) {
        self.id = id
        self.snapshot = snapshot
    }

    static func == (lhs: DetachedTabWindow, rhs: DetachedTabWindow) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// A separately managed Git diff window. A fresh identity permits multiple files to stay open.
struct GitDiffWindow: Codable, Hashable, Identifiable {
    let id: UUID
    let entry: GitEntry
    let root: URL
    let entries: [GitEntry]
    let scope: GitDiffScope

    init(id: UUID = UUID(), entry: GitEntry, root: URL, entries: [GitEntry] = [], scope: GitDiffScope = .unstaged) {
        self.id = id
        self.entry = entry
        self.root = root
        self.entries = entries.isEmpty ? [entry] : entries
        self.scope = scope
    }
}

struct GitCommitDiffWindow: Codable, Hashable, Identifiable {
    let id: UUID
    let commit: GitCommit
    let root: URL
    let gitOverridePath: String?

    init(
        id: UUID = UUID(),
        commit: GitCommit,
        root: URL,
        gitOverridePath: String?
    ) {
        self.id = id
        self.commit = commit
        self.root = root
        self.gitOverridePath = gitOverridePath
    }
}

/// The standalone Pin Me browsing workspace.
struct PinMeWindow: Codable, Hashable, Identifiable {
    let id: UUID

    init(id: UUID = UUID()) {
        self.id = id
    }
}
