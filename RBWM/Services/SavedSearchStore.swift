import Foundation

/// Persists Smart Folder definitions. Search execution remains in SearchService.
actor SavedSearchStore {
    static let shared = SavedSearchStore(store: PersistenceStore.shared)
    private static let fileName = "smart-folders.json"
    private(set) var searches: [SavedSearch] = []
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore = PersistenceStore()) { self.store = store }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault([SavedSearch].self, from: Self.fileName, default: [])
        searches = result.value
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        notice = result.notice
        hasLoaded = true
    }

    @discardableResult
    func save(name: String, query: SearchQuery, filters: FilterSet) async throws -> SavedSearch {
        try await load()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SavedSearchStoreError.emptyName }
        if let index = searches.firstIndex(where: {
            $0.name.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) {
            searches[index].query = query
            searches[index].filters = filters
            searches[index].updatedAt = Date()
            let saved = searches[index]
            try await persist()
            return saved
        }
        let saved = SavedSearch(name: trimmed, query: query, filters: filters)
        searches.append(saved)
        searches.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try await persist()
        return saved
    }

    func delete(id: UUID) async throws {
        try await load()
        searches.removeAll { $0.id == id }
        try await persist()
    }

    private func persist() async throws {
        try await store.save(searches, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStoreSavedSearchesChanged, object: nil)
    }
}

enum SavedSearchStoreError: Error, Equatable, LocalizedError, Sendable {
    case emptyName
    var errorDescription: String? { "Enter a name for this Smart Folder." }
}
