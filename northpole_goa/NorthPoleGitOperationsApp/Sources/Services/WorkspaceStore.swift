import Foundation

enum WorkspaceStoreError: Error, Equatable, LocalizedError, Sendable {
    case invalidName
    case emptyWorkspace
    case limitReached

    var errorDescription: String? {
        switch self {
        case .invalidName: "Enter a workspace name between 1 and 64 characters."
        case .emptyWorkspace: "A workspace must contain at least one tab."
        case .limitReached: "The workspace library is full. Delete a saved workspace before adding another."
        }
    }
}

/// A small, private local library of named tab collections.
actor WorkspaceStore {
    static let shared = WorkspaceStore(store: PersistenceStore.shared)
    static let limit = 20
    static let maximumNameLength = 64
    private static let fileName = "workspaces.json"

    private(set) var workspaces: [BrowserWorkspace] = []
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(
            [BrowserWorkspace].self,
            from: Self.fileName,
            default: []
        )
        workspaces = result.value
            .filter { !$0.tabs.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(Self.limit)
            .map { $0 }
        notice = result.notice
        hasLoaded = true
        if workspaces != result.value {
            try await store.save(workspaces, to: Self.fileName)
        }
    }

    /// Saving an existing name updates that workspace while retaining its stable ID.
    func save(_ workspace: BrowserWorkspace) async throws {
        let name = workspace.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= Self.maximumNameLength else {
            throw WorkspaceStoreError.invalidName
        }
        guard !workspace.tabs.isEmpty else { throw WorkspaceStoreError.emptyWorkspace }
        try await load()
        let previous = workspaces
        let normalizedName = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let existingIndex = workspaces.firstIndex {
            $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == normalizedName
        }
        if existingIndex == nil, workspaces.count >= Self.limit {
            throw WorkspaceStoreError.limitReached
        }
        let id = existingIndex.map { workspaces[$0].id } ?? workspace.id
        let saved = BrowserWorkspace(
            id: id,
            name: name,
            updatedAt: Date(),
            tabs: workspace.tabs,
            selectedTabID: workspace.selectedTabID,
            showSidebar: workspace.showSidebar,
            showPathBar: workspace.showPathBar,
            showToolbar: workspace.showToolbar,
            showHidden: workspace.showHidden,
            cardSize: workspace.cardSize,
            cornerStyle: workspace.cornerStyle,
            secondaryPane: workspace.secondaryPane,
            activePaneSide: workspace.activePaneSide
        )
        if let existingIndex {
            workspaces.remove(at: existingIndex)
        }
        workspaces.insert(saved, at: 0)
        do {
            try await store.save(workspaces, to: Self.fileName)
        } catch {
            workspaces = previous
            throw error
        }
        NotificationCenter.default.post(name: .rbwmStoreWorkspacesChanged, object: nil)
    }

    func delete(_ id: UUID) async throws {
        try await load()
        let previous = workspaces
        workspaces.removeAll { $0.id == id }
        guard workspaces.count != previous.count else { return }
        do {
            try await store.save(workspaces, to: Self.fileName)
        } catch {
            workspaces = previous
            throw error
        }
        NotificationCenter.default.post(name: .rbwmStoreWorkspacesChanged, object: nil)
    }
}
