import Foundation

/// The last 500 actions, kept locally for Quick Actions > Recent Actions.
actor ActivityLog {
    static let shared = ActivityLog(store: PersistenceStore.shared)
    static let limit = 500
    static let maximumTextLength = 512
    static let maximumDetailsLength = 2_048
    static let maximumLocationLength = 4_096
    private static let fileName = "activity-log.json"

    private(set) var entries: [ActivityEntry] = []
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    /// Never fails on corrupt data. Starts empty and sets \`notice\` instead.
    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault([ActivityEntry].self, from: Self.fileName, default: [])
        entries = result.value.prefix(Self.limit).map { entry in
            ActivityEntry(
                id: entry.id,
                date: entry.date,
                kind: entry.kind,
                text: String(entry.text.prefix(Self.maximumTextLength)),
                location: entry.location.map { String($0.prefix(Self.maximumLocationLength)) },
                details: entry.details.map { String($0.prefix(Self.maximumDetailsLength)) }
            )
        }
        notice = result.notice
        hasLoaded = true
    }

    /// Activity stores bounded labels and paths, never document contents or comment text.
    func record(
        _ kind: ActivityEntry.Kind,
        _ text: String,
        location: URL? = nil,
        details: String? = nil
    ) async throws {
        try await load()
        let previousEntries = entries
        entries.insert(ActivityEntry(
            kind: kind,
            text: String(text.prefix(Self.maximumTextLength)),
            location: location.map { String($0.standardizedFileURL.path.prefix(Self.maximumLocationLength)) },
            details: details.map { String($0.prefix(Self.maximumDetailsLength)) }
        ), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        do {
            try await store.save(entries, to: Self.fileName)
        } catch {
            entries = previousEntries
            throw error
        }
        NotificationCenter.default.post(name: .rbwmStoreActivityChanged, object: nil)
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
        NotificationCenter.default.post(name: .rbwmStoreActivityChanged, object: nil)
    }
}
