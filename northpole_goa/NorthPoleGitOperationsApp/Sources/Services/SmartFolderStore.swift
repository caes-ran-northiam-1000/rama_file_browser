import Foundation

struct SmartFolderDefinition: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var queryText: String
    var scope: SearchScope
    var roots: [URL]
    var filters: FilterSet
    var searchContents: Bool
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        queryText: String,
        scope: SearchScope,
        roots: [URL],
        filters: FilterSet = FilterSet(),
        searchContents: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.queryText = queryText
        self.scope = scope
        self.roots = Array(Set(roots.map(\.standardizedFileURL))).sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        self.filters = filters
        self.searchContents = searchContents
        self.updatedAt = updatedAt
    }
}

enum SmartFolderStoreError: Error, Equatable, LocalizedError {
    case invalidDefinition
    case limitReached

    var errorDescription: String? {
        switch self {
        case .invalidDefinition: "A Smart Folder needs a name, a search query, and at least one search root."
        case .limitReached: "The Smart Folder library is full. Delete one before adding another."
        }
    }
}

/// Saved searches are query definitions, not snapshots of file lists. They refresh against disk
/// whenever resolved, so moved, added and removed files do not become stale stored results.
actor SmartFolderStore {
    static let shared = SmartFolderStore(store: PersistenceStore.shared)
    static let limit = 100
    private static let fileName = "smart-folders.json"

    private let store: PersistenceStore
    private var definitions: [SmartFolderDefinition] = []
    private var hasLoaded = false

    init(store: PersistenceStore) { self.store = store }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(
            [SmartFolderDefinition].self,
            from: Self.fileName,
            default: []
        )
        definitions = Array(result.value.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.roots.isEmpty
        }.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.limit))
        hasLoaded = true
    }

    func all() async throws -> [SmartFolderDefinition] {
        try await load()
        return definitions
    }

    func save(_ definition: SmartFolderDefinition) async throws {
        try await load()
        let name = definition.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 64,
              !definition.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !definition.roots.isEmpty else { throw SmartFolderStoreError.invalidDefinition }
        let normalizedName = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let existing = definitions.firstIndex {
            $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == normalizedName
        }
        if existing == nil, definitions.count >= Self.limit { throw SmartFolderStoreError.limitReached }
        var saved = definition
        saved.name = name
        saved.updatedAt = Date()
        if let existing { definitions.remove(at: existing) }
        definitions.insert(saved, at: 0)
        try await store.save(definitions, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmSmartFoldersChanged, object: nil)
    }

    func delete(_ id: UUID) async throws {
        try await load()
        let previous = definitions
        definitions.removeAll { $0.id == id }
        guard previous.count != definitions.count else { return }
        try await store.save(definitions, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmSmartFoldersChanged, object: nil)
    }
}

/// Resolves each saved root independently and merges by stable URL identity.
struct SmartFolderResolver: Sendable {
    func resolve(_ definition: SmartFolderDefinition, showHidden: Bool = false) async throws -> [FileItem] {
        if definition.scope == .global {
            let query = SearchQuery(
                text: definition.queryText,
                scope: .global,
                root: nil,
                naturalLanguage: false,
                searchContents: definition.searchContents
            )
            let matches = try await SearchService().search(query, showHidden: showHidden)
            return FilterSetFiltering.apply(matches, filters: definition.filters)
        }

        var byURL: [URL: FileItem] = [:]
        for root in definition.roots {
            try Task.checkCancellation()
            let query = SearchQuery(
                text: definition.queryText,
                scope: definition.scope,
                root: definition.scope == .global ? nil : root,
                naturalLanguage: false,
                searchContents: definition.searchContents
            )
            let matches = try await SearchService().search(query, showHidden: showHidden)
            for item in matches { byURL[item.url.standardizedFileURL] = item }
        }
        let merged = Array(byURL.values)
        return FilterSetFiltering.apply(merged, filters: definition.filters)
    }
}
