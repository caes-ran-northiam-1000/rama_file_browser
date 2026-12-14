import Foundation

private enum StoredActivityKind: Codable {
    case active(ActivityEntry.Kind)
    case retired

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        if rawValue == "tag" {
            self = .retired
        } else if let kind = ActivityEntry.Kind(rawValue: rawValue) {
            self = .active(kind)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown activity kind: \(rawValue)"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .active(let kind):
            try container.encode(kind.rawValue)
        case .retired:
            try container.encode("tag")
        }
    }
}

private struct StoredActivityEntry: Codable {
    let id: UUID
    let date: Date
    let kind: StoredActivityKind
    let text: String
    let location: String?
    let details: String?
}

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
        let result = try await store.loadOrDefault([StoredActivityEntry].self, from: Self.fileName, default: [])
        var removedRetiredEntries = false
        let recognizedEntries = result.value.compactMap { stored -> ActivityEntry? in
            guard case .active(let kind) = stored.kind else {
                removedRetiredEntries = true
                return nil
            }
            return ActivityEntry(id: stored.id, date: stored.date, kind: kind, text: stored.text,
                                 location: stored.location, details: stored.details)
        }
        var boundedEntries: [ActivityEntry] = []
        for entry in recognizedEntries.prefix(Self.limit) {
            boundedEntries.append(ActivityEntry(
                id: entry.id,
                date: entry.date,
                kind: entry.kind,
                text: String(entry.text.prefix(Self.maximumTextLength)),
                location: entry.location.map { String($0.prefix(Self.maximumLocationLength)) },
                details: entry.details.map { String($0.prefix(Self.maximumDetailsLength)) }
            ))
        }
        entries = boundedEntries
        if removedRetiredEntries {
            try await store.save(entries, to: Self.fileName)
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
