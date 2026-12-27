import Foundation

struct FolderViewProfile: Codable, Equatable, Sendable {
    let folderPath: String
    var viewMode: ViewMode
    var sortKey: SortKey
    var sortAscending: Bool
    var filters: FilterSet
    var updatedAt: Date

    init(folder: URL, viewMode: ViewMode, sortKey: SortKey, sortAscending: Bool, filters: FilterSet) {
        folderPath = folder.standardizedFileURL.path
        self.viewMode = viewMode
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.filters = filters
        updatedAt = Date()
    }
}

/// Per-folder display preferences remain separate from tab snapshots: reopening a folder can
/// restore its preferred layout without overwriting the user's workspace or navigation history.
actor ViewProfileStore {
    static let shared = ViewProfileStore(store: PersistenceStore.shared)
    private static let fileName = "folder-view-profiles.json"
    private let store: PersistenceStore
    private var profiles: [String: FolderViewProfile] = [:]
    private var hasLoaded = false

    init(store: PersistenceStore) { self.store = store }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(
            [FolderViewProfile].self,
            from: Self.fileName,
            default: []
        )
        profiles = Dictionary(result.value.map { ($0.folderPath, $0) }, uniquingKeysWith: { _, latest in latest })
        hasLoaded = true
    }

    func profile(for folder: URL) async throws -> FolderViewProfile? {
        try await load()
        return profiles[folder.standardizedFileURL.path]
    }

    func save(_ profile: FolderViewProfile) async throws {
        try await load()
        profiles[profile.folderPath] = profile
        try await persist()
        NotificationCenter.default.post(name: .rbwmFolderViewProfileChanged, object: profile.folderPath)
    }

    func delete(for folder: URL) async throws {
        try await load()
        profiles.removeValue(forKey: folder.standardizedFileURL.path)
        try await persist()
        NotificationCenter.default.post(name: .rbwmFolderViewProfileChanged, object: folder.standardizedFileURL.path)
    }

    private func persist() async throws {
        let values = profiles.values.sorted { $0.folderPath < $1.folderPath }
        try await store.save(values, to: Self.fileName)
    }
}
