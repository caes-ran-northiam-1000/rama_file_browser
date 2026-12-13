import Foundation

/// The last 50 actions, kept locally for Quick Actions > Recent Actions (brief §8.10).
actor ActivityLog {
    static let shared = ActivityLog(store: PersistenceStore.shared)
    static let limit = 50
    private static let fileName = "activity-log.json"

    private(set) var entries: [ActivityEntry] = []
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    /// Never fails on corrupt data. Starts empty and sets `notice` instead (brief §14).
    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault([ActivityEntry].self, from: Self.fileName, default: [])
        entries = result.value
        notice = result.notice
        hasLoaded = true
    }

    /// Stores the entry first, then persists. Entry text must never include file contents or comment text.
    func record(_ kind: ActivityEntry.Kind, _ text: String) async throws {
        try await load()
        entries.insert(ActivityEntry(kind: kind, text: text), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        try await store.save(entries, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStoreActivityChanged, object: nil)
    }
}
