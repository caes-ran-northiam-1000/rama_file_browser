import Foundation

private struct DurableOperationStoreSnapshot: Codable, Sendable {
    var copyJobs: [DurableCopyJob] = []
    var undoEntries: [DurableUndoEntry] = []
}

/// Durable, allow-listed filesystem recovery state. No shell commands or arbitrary closures are stored.
actor DurableOperationStore {
    static let shared = DurableOperationStore(store: PersistenceStore.shared)
    static let maximumCopyJobs = 30
    static let maximumUndoEntries = 200
    private static let fileName = "durable-operation-journal.json"

    private let store: PersistenceStore
    private var snapshot = DurableOperationStoreSnapshot()
    private var hasLoaded = false
    private var hasReconciledLaunchState = false
    private var launchReconciliationTask: Task<Void, Error>?
    private var isJournalAccessLocked = false
    private var journalAccessWaiters: [CheckedContinuation<Void, Never>] = []
    private var didClaimPresentation = false

    init(store: PersistenceStore) {
        self.store = store
    }

    func createCopyJob(items: [(source: URL, destinationFolder: URL)]) async throws -> DurableCopyJob {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        guard !items.isEmpty else { throw DurableOperationError.unsupportedOperation }
        var durableItems: [DurableCopyItem] = []
        durableItems.reserveCapacity(items.count)
        for item in items {
            guard let sourceIdentity = FileOperations.identity(of: item.source),
                  let sourceSnapshot = FileOperations.operationSnapshot(of: item.source),
                  let destinationIdentity = FileOperations.identity(of: item.destinationFolder) else {
                throw DurableOperationError.accessUnavailable
            }
            durableItems.append(DurableCopyItem(
                id: UUID(),
                displayName: item.source.lastPathComponent,
                sourceBookmark: try FileAccessBookmark.capture(item.source),
                sourceIdentity: PersistedFileIdentity(sourceIdentity),
                sourceSnapshot: PersistedFileOperationSnapshot(sourceSnapshot),
                destinationFolderBookmark: try FileAccessBookmark.capture(item.destinationFolder),
                destinationFolderIdentity: PersistedFileIdentity(destinationIdentity),
                state: .pending,
                reviewReason: nil,
                outputBookmark: nil,
                outputIdentity: nil
            ))
        }
        let previousSnapshot = snapshot
        let now = Date()
        let job = DurableCopyJob(
            id: UUID(),
            createdAt: now,
            updatedAt: now,
            state: .queued,
            items: durableItems
        )
        snapshot.copyJobs.insert(job, at: 0)
        pruneTerminalCopyJobs()
        try await saveOrRollback(to: previousSnapshot)
        return job
    }

    func markItemInProgress(jobID: UUID, itemID: UUID) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        try mutateItem(jobID: jobID, itemID: itemID) { item in
            item.state = .inProgress
        }
        updateJobState(jobID, to: .running)
        try await saveOrRollback(to: previousSnapshot)
    }

    func markItemCompleted(jobID: UUID, itemID: UUID, outputURL: URL) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        guard let outputIdentity = FileOperations.identity(of: outputURL) else {
            throw DurableOperationError.accessUnavailable
        }
        let outputBookmark = try FileAccessBookmark.capture(outputURL)
        try await mutateItem(jobID: jobID, itemID: itemID) { item in
            item.state = .completed
            item.outputBookmark = outputBookmark
            item.outputIdentity = PersistedFileIdentity(outputIdentity)
        }
        updateJobCompletion(jobID)
        try await saveOrRollback(to: previousSnapshot)
    }

    func markItemFailed(jobID: UUID, itemID: UUID) async throws {
        try await markItemNeedsReview(jobID: jobID, itemID: itemID)
    }

    /// An item that was active during a crash or failed after its publish boundary is ambiguous.
    /// It is never eligible for automatic replay.
    func markItemNeedsReview(
        jobID: UUID,
        itemID: UUID,
        reason: DurableCopyReviewReason = .ambiguousOutcome
    ) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        try mutateItem(jobID: jobID, itemID: itemID) { item in
            item.state = .needsReview
            item.reviewReason = reason
        }
        updateJobState(jobID, to: .interrupted)
        try await saveOrRollback(to: previousSnapshot)
    }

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
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        var changed = false
        for jobIndex in snapshot.copyJobs.indices {
            var job = snapshot.copyJobs[jobIndex]
            guard job.state == .queued || job.state == .running else { continue }
            for itemIndex in job.items.indices where job.items[itemIndex].state == .inProgress {
                job.items[itemIndex].state = .needsReview
                job.items[itemIndex].reviewReason = .interrupted
                changed = true
            }
            if job.items.contains(where: { $0.state == .pending || $0.state == .failed || $0.state == .needsReview }) {
                job.state = .interrupted
            } else {
                job.state = .completed
            }
            job.updatedAt = Date()
            snapshot.copyJobs[jobIndex] = job
            changed = true
        }
        for index in snapshot.undoEntries.indices where snapshot.undoEntries[index].effectiveExecutionState == .applying {
            snapshot.undoEntries[index].executionState = .needsReview
            snapshot.undoEntries[index].updatedAt = Date()
            changed = true
        }
        if changed { try await saveOrRollback(to: previousSnapshot) }
    }

    func recoverableCopyJobs() async throws -> [DurableCopyJob] {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        return snapshot.copyJobs.filter {
            $0.state != .dismissed && ($0.pendingCount > 0 || $0.needsReviewCount > 0)
        }
    }

    func allUndoEntries() async throws -> [DurableUndoEntry] {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        return snapshot.undoEntries.sorted { $0.updatedAt > $1.updatedAt }
    }

    func claimRecoveryPresentation() -> Bool {
        guard !didClaimPresentation else { return false }
        didClaimPresentation = true
        return true
    }

    func dismissCopyJob(_ id: UUID) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        guard let index = snapshot.copyJobs.firstIndex(where: { $0.id == id }) else { return }
        snapshot.copyJobs[index].state = .dismissed
        snapshot.copyJobs[index].updatedAt = Date()
        try await saveOrRollback(to: previousSnapshot)
    }

    func upsertUndoEntry(
        id: UUID,
        label: String,
        descriptor: DurableUndoDescriptor,
        direction: DurableUndoDirection
    ) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        let now = Date()
        if let index = snapshot.undoEntries.firstIndex(where: { $0.id == id }) {
            snapshot.undoEntries[index].label = String(label.prefix(80))
            snapshot.undoEntries[index].descriptor = descriptor
            snapshot.undoEntries[index].direction = direction
            snapshot.undoEntries[index].updatedAt = now
        } else {
            snapshot.undoEntries.insert(DurableUndoEntry(
                id: id,
                label: String(label.prefix(80)),
                direction: direction,
                descriptor: descriptor,
                createdAt: now,
                updatedAt: now,
                executionState: .ready
            ), at: 0)
        }
        pruneUndoEntries()
        try await saveOrRollback(to: previousSnapshot)
    }

    func removeUndoEntry(_ id: UUID) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        snapshot.undoEntries.removeAll { $0.id == id }
        try await saveOrRollback(to: previousSnapshot)
    }

    func beginUndoExecution(
        _ id: UUID,
        expectedDescriptor: DurableUndoDescriptor? = nil,
        expectedDirection: DurableUndoDirection? = nil
    ) async throws -> DurableUndoEntry? {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        guard let index = snapshot.undoEntries.firstIndex(where: { $0.id == id }) else { return nil }
        guard snapshot.undoEntries[index].effectiveExecutionState == .ready else {
            throw DurableOperationError.undoNeedsReview
        }
        if let expectedDescriptor, snapshot.undoEntries[index].descriptor != expectedDescriptor {
            throw DurableOperationError.staleUndoAction
        }
        if let expectedDirection, snapshot.undoEntries[index].direction != expectedDirection {
            throw DurableOperationError.staleUndoAction
        }
        snapshot.undoEntries[index].executionState = .applying
        snapshot.undoEntries[index].updatedAt = Date()
        try await saveOrRollback(to: previousSnapshot)
        return snapshot.undoEntries[index]
    }

    func completeUndoExecution(
        _ id: UUID,
        inverse: DurableUndoDescriptor,
        direction: DurableUndoDirection
    ) async throws -> DurableUndoEntry? {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        guard let index = snapshot.undoEntries.firstIndex(where: { $0.id == id }),
              snapshot.undoEntries[index].effectiveExecutionState == .applying else {
            throw DurableOperationError.undoNeedsReview
        }
        snapshot.undoEntries[index].descriptor = inverse
        snapshot.undoEntries[index].direction = direction
        snapshot.undoEntries[index].executionState = .ready
        snapshot.undoEntries[index].updatedAt = Date()
        try await saveOrRollback(to: previousSnapshot)
        return snapshot.undoEntries[index]
    }

    func markUndoNeedsReview(_ id: UUID) async throws {
        await acquireJournalAccess()
        defer { releaseJournalAccess() }
        try await load()
        let previousSnapshot = snapshot
        guard let index = snapshot.undoEntries.firstIndex(where: { $0.id == id }) else { return }
        snapshot.undoEntries[index].executionState = .needsReview
        snapshot.undoEntries[index].updatedAt = Date()
        try await saveOrRollback(to: previousSnapshot)
    }

    func applyPersistentUndo(_ id: UUID) async throws -> DurableUndoEntry? {
        guard let entry = try await beginUndoExecution(id) else { return nil }
        do {
            let inverse = try DurableUndoExecutor.apply(entry.descriptor)
            return try await completeUndoExecution(id, inverse: inverse, direction: entry.direction.toggled)
        } catch {
            try? await markUndoNeedsReview(id)
            throw error
        }
    }

    private func mutateItem(
        jobID: UUID,
        itemID: UUID,
        change: (inout DurableCopyItem) -> Void
    ) throws {
        guard let jobIndex = snapshot.copyJobs.firstIndex(where: { $0.id == jobID }),
              let itemIndex = snapshot.copyJobs[jobIndex].items.firstIndex(where: { $0.id == itemID }) else {
            throw DurableOperationError.unsupportedOperation
        }
        change(&snapshot.copyJobs[jobIndex].items[itemIndex])
        snapshot.copyJobs[jobIndex].updatedAt = Date()
    }

    private func updateJobState(_ id: UUID, to state: DurableCopyJobState) {
        guard let index = snapshot.copyJobs.firstIndex(where: { $0.id == id }) else { return }
        snapshot.copyJobs[index].state = state
        snapshot.copyJobs[index].updatedAt = Date()
    }

    private func updateJobCompletion(_ id: UUID) {
        guard let index = snapshot.copyJobs.firstIndex(where: { $0.id == id }) else { return }
        let items = snapshot.copyJobs[index].items
        if items.allSatisfy({ $0.state == .completed }) {
            snapshot.copyJobs[index].state = .completed
        } else if items.allSatisfy({ $0.state == .completed || $0.state == .needsReview || $0.state == .failed }) {
            snapshot.copyJobs[index].state = .interrupted
        } else {
            snapshot.copyJobs[index].state = .running
        }
        snapshot.copyJobs[index].updatedAt = Date()
    }

    private func load() async throws {
        guard !hasLoaded else { return }
        // Never turn a corrupt or newer journal into an empty snapshot: the next save would
        // otherwise overwrite recoverable user data. Strict loading leaves the original untouched.
        snapshot = try await store.load(
            DurableOperationStoreSnapshot.self,
            from: Self.fileName
        ) ?? DurableOperationStoreSnapshot()
        hasLoaded = true
    }

    private func pruneTerminalCopyJobs() {
        guard snapshot.copyJobs.count > Self.maximumCopyJobs else { return }
        for index in snapshot.copyJobs.indices.reversed() where snapshot.copyJobs.count > Self.maximumCopyJobs {
            let state = snapshot.copyJobs[index].state
            guard state == .completed || state == .dismissed else { continue }
            snapshot.copyJobs.remove(at: index)
        }
    }

    /// Ready history is bounded, but applying/review records contain unresolved transaction state
    /// and must never be discarded merely to satisfy a count limit.
    private func pruneUndoEntries() {
        snapshot.undoEntries.sort { $0.updatedAt > $1.updatedAt }
        guard snapshot.undoEntries.count > Self.maximumUndoEntries else { return }
        for index in snapshot.undoEntries.indices.reversed() where snapshot.undoEntries.count > Self.maximumUndoEntries {
            guard snapshot.undoEntries[index].effectiveExecutionState == .ready else { continue }
            snapshot.undoEntries.remove(at: index)
        }
    }

    /// Actor methods are re-entrant across disk awaits. This gate keeps journal mutations
    /// and their rollback snapshots atomic across independent windows and tasks.
    private func acquireJournalAccess() async {
        if !isJournalAccessLocked {
            isJournalAccessLocked = true
            return
        }
        await withCheckedContinuation { continuation in
            journalAccessWaiters.append(continuation)
        }
    }

    private func releaseJournalAccess() {
        if !journalAccessWaiters.isEmpty {
            let next = journalAccessWaiters.removeFirst()
            next.resume()
        } else {
            isJournalAccessLocked = false
        }
    }

    private func saveOrRollback(to previousSnapshot: DurableOperationStoreSnapshot) async throws {
        do {
            try await store.save(snapshot, to: Self.fileName, durability: .durable)
        } catch {
            snapshot = previousSnapshot
            throw error
        }
    }
}
