import Foundation

/// Privacy-bounded, local record of operation progress. It deliberately stores no file paths,
/// names, contents, credentials, or executable command text.
struct OperationHistoryRecord: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let createdAt: Date
    var updatedAt: Date
    var state: String
    var completedItems: Int
    var processedItems: Int
    var totalItems: Int
    var bytesProcessed: Int64
    var bytesTotal: Int64
    var failedItemCount: Int? = nil
}

actor OperationHistoryStore {
    static let shared = OperationHistoryStore(store: PersistenceStore.shared)
    static let limit = 100
    private static let fileName = "operation-history.json"

    private let store: PersistenceStore
    private var records: [OperationHistoryRecord] = []
    private var hasLoaded = false

    init(store: PersistenceStore) {
        self.store = store
    }

    func load() async throws {
        guard !hasLoaded else { return }
        let loaded = try await store.loadOrDefault(
            [OperationHistoryRecord].self,
            from: Self.fileName,
            default: []
        )
        records = Array(loaded.value.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.limit))
        hasLoaded = true
    }

    func recentRecords() async throws -> [OperationHistoryRecord] {
        try await load()
        return records.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Progress writes can arrive from independent UI tasks. A checkpoint never moves backwards.
    func record(_ progress: FileOperationProgress) async throws {
        try await load()
        let now = Date()
        let incoming = OperationHistoryRecord(
            id: progress.id,
            title: String(progress.title.prefix(120)),
            createdAt: progress.startedAt,
            updatedAt: now,
            state: Self.stateName(progress.state),
            completedItems: progress.completed,
            processedItems: progress.processed,
            totalItems: progress.total,
            bytesProcessed: progress.bytesProcessed,
            bytesTotal: progress.bytesTotal,
            failedItemCount: progress.failedItemCount
        )

        if let index = records.firstIndex(where: { $0.id == incoming.id }) {
            guard incoming.processedItems >= records[index].processedItems else { return }
            records[index] = incoming
        } else {
            records.insert(incoming, at: 0)
        }
        records.sort { $0.updatedAt > $1.updatedAt }
        if records.count > Self.limit {
            records.removeLast(records.count - Self.limit)
        }
        try await store.save(records, to: Self.fileName)
    }

    private static func stateName(_ state: FileOperationState) -> String {
        switch state {
        case .preparing: "Preparing"
        case .running: "Running"
        case .paused: "Paused"
        case .cancelling: "Cancelling"
        case .completed: "Completed"
        case .cancelled: "Cancelled"
        case .cancelledWithErrors: "Cancelled with errors"
        case .completedWithErrors: "Completed with errors"
        }
    }
}
