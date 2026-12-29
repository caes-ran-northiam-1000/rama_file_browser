import Foundation

/// A reusable search request. It stores query configuration only, never result contents.
struct SearchHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let date: Date
    let query: String
    let root: URL
    let scope: SearchScope
    let naturalLanguage: Bool
    let searchContents: Bool

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        query: String,
        root: URL,
        scope: SearchScope,
        naturalLanguage: Bool,
        searchContents: Bool
    ) {
        self.id = id
        self.date = date
        self.query = query
        self.root = root.standardizedFileURL
        self.scope = scope
        self.naturalLanguage = naturalLanguage
        self.searchContents = searchContents
    }

    var displayScope: String {
        switch scope {
        case .currentFolder: "This Folder"
        case .recursive: "Subfolders"
        case .global: "This Mac"
        }
    }

    var displayRoot: String {
        if scope == .global { return "This Mac" }
        return root.path == "/" ? "Computer" : root.lastPathComponent
    }

    fileprivate var deduplicationKey: String {
        [
            query.trimmingCharacters(in: .whitespacesAndNewlines).folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current
            ),
            root.standardizedFileURL.path,
            scope.rawValue,
            naturalLanguage ? "1" : "0",
            searchContents ? "1" : "0"
        ].joined(separator: "\u{1F}")
    }
}

/// A bounded local list of completed search requests, shared by all search windows.
actor SearchHistoryStore {
    static let shared = SearchHistoryStore(store: PersistenceStore.shared)
    static let limit = 30
    private static let fileName = "search-history.json"

    private(set) var entries: [SearchHistoryEntry] = []
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(
            [SearchHistoryEntry].self,
            from: Self.fileName,
            default: []
        )
        var seen = Set<String>()
        entries = result.value
            .sorted { $0.date > $1.date }
            .filter { seen.insert($0.deduplicationKey).inserted }
            .prefix(Self.limit)
            .map { $0 }
        notice = result.notice
        hasLoaded = true
        if entries != result.value {
            try await store.save(entries, to: Self.fileName)
        }
    }

    func record(_ entry: SearchHistoryEntry) async throws {
        let query = entry.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        try await load()
        let previousEntries = entries
        entries.removeAll { $0.deduplicationKey == entry.deduplicationKey }
        entries.insert(
            SearchHistoryEntry(
                id: entry.id,
                date: Date(),
                query: String(query.prefix(1_024)),
                root: entry.root,
                scope: entry.scope,
                naturalLanguage: entry.naturalLanguage,
                searchContents: entry.searchContents
            ),
            at: 0
        )
        if entries.count > Self.limit {
            entries.removeLast(entries.count - Self.limit)
        }
        do {
            try await store.save(entries, to: Self.fileName)
        } catch {
            entries = previousEntries
            throw error
        }
        NotificationCenter.default.post(name: .rbwmStoreSearchHistoryChanged, object: nil)
    }

    func clear() async throws {
        try await load()
        let previousEntries = entries
        entries.removeAll()
        do {
            try await store.save(entries, to: Self.fileName)
        } catch {
            entries = previousEntries
            throw error
        }
        NotificationCenter.default.post(name: .rbwmStoreSearchHistoryChanged, object: nil)
    }
}
