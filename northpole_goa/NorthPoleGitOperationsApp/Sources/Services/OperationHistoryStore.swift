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
    var failedItemCount: Int?
}

actor OperationHistoryStore {
    static let shared = OperationHistoryStore(store: PersistenceStore.shared)
    static let limit = 100
    private static let fileName = "operation-history.json"

    private let store: PersistenceStore
    private var records: [OperationHistoryRecord] = []
    private var hasLoaded = false
    private var hasReconciledLaunchState = false
    private var launchReconciliationTask: Task<Void, Error>?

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

    func dismiss(_ id: UUID) async throws {
        try await load()
        let updatedRecords = records.filter { $0.id != id }
        guard updatedRecords.count != records.count else { return }
        records = updatedRecords
        try await store.save(records, to: Self.fileName)
    }

    /// Marks a previously active job interrupted once per process launch. This never retries
    /// filesystem mutations: only a serializable operation descriptor with fresh security
    /// bookmarks can safely support automatic recovery.
    func markInterruptedJobs() async throws {
        guard !hasReconciledLaunchState else { return }
        if let launchReconciliationTask {
            try await launchReconciliationTask.value
            return
        }

        let task = Task { try await self.reconcileInterruptedJobs() }
        launchReconciliationTask = task
        do {
            try await task.value
            hasReconciledLaunchState = true
            launchReconciliationTask = nil
        } catch {
            launchReconciliationTask = nil
            throw error
        }
    }

    private func reconcileInterruptedJobs() async throws {
        try await load()
        let activeStates: Set<String> = ["Preparing", "Queued", "Running", "Paused", "Cancelling"]
        let now = Date()
        var changed = false
        records = records.map { record in
            guard activeStates.contains(record.state) else { return record }
            var interrupted = record
            interrupted.state = "Interrupted"
            interrupted.updatedAt = now
            changed = true
            return interrupted
        }
        if changed {
            records.sort { $0.updatedAt > $1.updatedAt }
            try await store.save(records, to: Self.fileName)
        }
    }

    /// Progress writes can arrive from independent UI tasks. A checkpoint never moves backwards.
    func record(_ progress: FileOperationProgress) async throws {
        try await load()
        let now = Date()
        let incoming = OperationHistoryRecord(
            id: progress.id,
            title: Self.privacyBoundedTitle(progress.title),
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
            let current = records[index]
            guard incoming.processedItems >= current.processedItems,
                  incoming.bytesProcessed >= current.bytesProcessed else { return }
            if Self.isTerminal(current.state), !Self.isTerminal(incoming.state) { return }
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

    /// History labels are intentionally categorical so destination and item names never
    /// leak through a dynamic progress title.
    private static func privacyBoundedTitle(_ title: String) -> String {
        let value = title.lowercased()
        if value.contains("copy") { return "Copy operation" }
        if value.contains("move") { return "Move operation" }
        if value.contains("duplicate") { return "Duplicate operation" }
        if value.contains("rename") { return "Rename operation" }
        if value.contains("trash") || value.contains("delete") { return "Delete operation" }
        if value.contains("retry") { return "Retry file operation" }
        return "File operation"
    }

    private static func isTerminal(_ state: String) -> Bool {
        [
            "Interrupted", "Completed", "Cancelled",
            "Cancelled with errors", "Completed with errors"
        ].contains(state)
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
