import Foundation

/// Bookmark bytes are kept in the owner-only Application Support store. A security-scoped
/// bookmark is preferred; an ordinary bookmark is recorded explicitly for this unsandboxed build.
struct FileAccessBookmark: Codable, Equatable, Sendable {
    let data: Data
    let hasSecurityScope: Bool

    static func capture(_ url: URL) throws -> FileAccessBookmark {
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            return FileAccessBookmark(data: bookmark, hasSecurityScope: true)
        } catch {
            let bookmark = try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            return FileAccessBookmark(data: bookmark, hasSecurityScope: false)
        }
    }

    func resolve() throws -> ResolvedFileAccess {
        var isStale = false
        let options: URL.BookmarkResolutionOptions = hasSecurityScope ? [.withSecurityScope] : []
        let url = try URL(
            resolvingBookmarkData: data,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        guard !isStale else {
            throw DurableOperationError.staleBookmark
        }
        let didStart = url.startAccessingSecurityScopedResource()
        guard !hasSecurityScope || didStart else {
            throw DurableOperationError.accessUnavailable
        }
        return ResolvedFileAccess(url: url, didStartAccessing: didStart)
    }
}

/// Holds a security scope for as long as the resolved URL is in use.
final class ResolvedFileAccess: @unchecked Sendable {
    let url: URL
    private let didStartAccessing: Bool

    init(url: URL, didStartAccessing: Bool) {
        self.url = url
        self.didStartAccessing = didStartAccessing
    }

    deinit {
        if didStartAccessing {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

enum DurableOperationError: Error, LocalizedError, Equatable {
    case staleBookmark
    case accessUnavailable
    case sourceChanged
    case destinationChanged
    case itemChanged
    case destinationOccupied
    case unsupportedOperation
    case undoNeedsReview
    case staleUndoAction

    var errorDescription: String? {
        switch self {
        case .staleBookmark:
            "A saved file-access bookmark is stale. Re-select the item to grant access again."
        case .accessUnavailable:
            "macOS did not grant access to the saved location. Re-select it in Finder."
        case .sourceChanged:
            "The source changed after this operation was saved. It was not copied."
        case .destinationChanged:
            "The destination folder changed after this operation was saved. The operation was not resumed."
        case .itemChanged:
            "The item changed after the original operation. Undo was not applied."
        case .destinationOccupied:
            "The original destination is occupied. No existing item was overwritten."
        case .unsupportedOperation:
            "This operation does not have a safe restart-persistent inverse."
        case .undoNeedsReview:
            "This undo operation was interrupted or previously failed. Review the filesystem before trying it again."
        case .staleUndoAction:
            "This native Undo/Redo action is out of date. Open Tools → Operation Recovery to use the current saved action."
        }
    }
}

/// Codable form of the filesystem identity used by the normal in-session safety checks.
struct PersistedFileIdentity: Codable, Equatable, Sendable {
    let device: Int64
    let inode: UInt64
    let birthNanoseconds: Int64
    let modificationNanoseconds: Int64
    let changeNanoseconds: Int64
    let size: Int64

    init(_ identity: FileIdentity) {
        device = Int64(identity.device)
        inode = UInt64(identity.inode)
        birthNanoseconds = identity.birthNanoseconds
        modificationNanoseconds = identity.modificationNanoseconds
        changeNanoseconds = identity.changeNanoseconds
        size = Int64(identity.size)
    }

    func matches(_ url: URL) -> Bool {
        guard let current = FileOperations.identity(of: url) else { return false }
        return self == PersistedFileIdentity(current)
    }

    /// Directory contents legitimately change during multi-item operations. Parent checks
    /// therefore validate the directory object, not its mutable size/mtime/ctime.
    func matchesStableContainer(_ url: URL) -> Bool {
        guard let current = FileOperations.identity(of: url) else { return false }
        let actual = PersistedFileIdentity(current)
        return device == actual.device
            && inode == actual.inode
            && birthNanoseconds == actual.birthNanoseconds
    }
}

struct PersistedFileOperationSnapshot: Codable, Equatable, Sendable {
    let rootIdentity: PersistedFileIdentity
    let digest: Data

    init(_ snapshot: FileOperationSnapshot) {
        rootIdentity = PersistedFileIdentity(snapshot.rootIdentity)
        digest = snapshot.digest
    }

    func matches(_ url: URL) -> Bool {
        guard let current = FileOperations.operationSnapshot(of: url) else { return false }
        return self == PersistedFileOperationSnapshot(current)
    }
}

enum DurableCopyItemState: String, Codable, Equatable, Sendable {
    case pending
    case inProgress
    case completed
    case failed
    case needsReview
}

enum DurableCopyJobState: String, Codable, Equatable, Sendable {
    case queued
    case running
    case interrupted
    case completed
    case dismissed
}

enum DurableCopyReviewReason: String, Codable, Equatable, Sendable {
    case sourceChanged
    case destinationChanged
    case accessUnavailable
    case interrupted
    case ambiguousOutcome

    var explanation: String {
        switch self {
        case .sourceChanged:
            "The source item or one of its contents changed after the batch was saved."
        case .destinationChanged:
            "The destination folder is no longer the same folder recorded by the batch."
        case .accessUnavailable:
            "The saved location could not be accessed. Re-select it in Finder to grant access."
        case .interrupted:
            "The app stopped while this item was being processed. Its publish result is unknown."
        case .ambiguousOutcome:
            "The transfer ended without a verifiable completion result. Inspect the destination before retrying."
        }
    }

    static func classify(_ error: Error) -> DurableCopyReviewReason {
        guard let durableError = error as? DurableOperationError else { return .ambiguousOutcome }
        switch durableError {
        case .sourceChanged, .itemChanged:
            .sourceChanged
        case .destinationChanged, .destinationOccupied:
            .destinationChanged
        case .staleBookmark, .accessUnavailable:
            .accessUnavailable
        case .unsupportedOperation, .undoNeedsReview, .staleUndoAction:
            .ambiguousOutcome
        }
    }
}

struct DurableCopyItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let displayName: String?
    let sourceBookmark: FileAccessBookmark
    let sourceIdentity: PersistedFileIdentity
    let sourceSnapshot: PersistedFileOperationSnapshot?
    let destinationFolderBookmark: FileAccessBookmark
    let destinationFolderIdentity: PersistedFileIdentity
    var state: DurableCopyItemState
    var reviewReason: DurableCopyReviewReason?
    var outputBookmark: FileAccessBookmark?
    var outputIdentity: PersistedFileIdentity?
}

struct DurableCopyJob: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    var state: DurableCopyJobState
    var items: [DurableCopyItem]

    var pendingCount: Int {
        items.filter { $0.state == .pending }.count
    }

    var needsReviewCount: Int {
        items.filter { $0.state == .needsReview || $0.state == .failed }.count
    }

    var completedCount: Int {
        items.filter { $0.state == .completed }.count
    }
}

enum DurableUndoDirection: String, Codable, Equatable, Sendable {
    case undo
    case redo

    var toggled: DurableUndoDirection { self == .undo ? .redo : .undo }
}

/// Only these known operations can be reconstructed after relaunch.
/// Arbitrary Swift closures are never serialized or executed from disk.
enum DurableUndoDescriptor: Codable, Equatable, Sendable {
    case rename(
        item: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case move(
        item: FileAccessBookmark,
        itemParentIdentity: PersistedFileIdentity?,
        targetParent: FileAccessBookmark,
        targetParentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case copyCreated(
        output: FileAccessBookmark,
        source: FileAccessBookmark,
        sourceIdentity: PersistedFileIdentity,
        destinationFolder: FileAccessBookmark,
        destinationFolderIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    )
    case restoreBinnedCopy(
        binItem: FileAccessBookmark,
        source: FileAccessBookmark,
        sourceIdentity: PersistedFileIdentity,
        destinationFolder: FileAccessBookmark,
        destinationFolderIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case restoreBinnedItem(
        binItem: FileAccessBookmark,
        originalParent: FileAccessBookmark,
        originalParentIdentity: PersistedFileIdentity,
        originalName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case trashItem(
        item: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        expectedIdentity: PersistedFileIdentity
    )
    case createdItem(
        output: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    )
    case restoreCreatedItemFromBin(
        binItem: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case grouped([DurableUndoDescriptor])

    static func rename(item url: URL, targetName: String, expectedIdentity: FileIdentity?) -> DurableUndoDescriptor? {
        guard let expectedIdentity,
              let parentIdentity = FileOperations.identity(of: url.deletingLastPathComponent()),
              let bookmark = try? FileAccessBookmark.capture(url) else { return nil }
        return .rename(
            item: bookmark,
            parentIdentity: PersistedFileIdentity(parentIdentity),
            targetName: targetName,
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func move(item url: URL, to alternateURL: URL, expectedIdentity: FileIdentity?) -> DurableUndoDescriptor? {
        let currentParentURL = url.deletingLastPathComponent()
        let targetParentURL = alternateURL.deletingLastPathComponent()
        guard let expectedIdentity,
              let currentParentIdentity = FileOperations.identity(of: currentParentURL),
              let targetParentIdentity = FileOperations.identity(of: targetParentURL),
              let itemBookmark = try? FileAccessBookmark.capture(url),
              let parentBookmark = try? FileAccessBookmark.capture(targetParentURL) else {
            return nil
        }
        return .move(
            item: itemBookmark,
            itemParentIdentity: PersistedFileIdentity(currentParentIdentity),
            targetParent: parentBookmark,
            targetParentIdentity: PersistedFileIdentity(targetParentIdentity),
            targetName: alternateURL.lastPathComponent,
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func restoreBinnedItem(binItemURL: URL, to originalURL: URL) -> DurableUndoDescriptor? {
        let parentURL = originalURL.deletingLastPathComponent()
        guard let expectedIdentity = FileOperations.identity(of: binItemURL),
              let parentIdentity = FileOperations.identity(of: parentURL),
              let binBookmark = try? FileAccessBookmark.capture(binItemURL),
              let parentBookmark = try? FileAccessBookmark.capture(parentURL) else { return nil }
        return .restoreBinnedItem(
            binItem: binBookmark,
            originalParent: parentBookmark,
            originalParentIdentity: PersistedFileIdentity(parentIdentity),
            originalName: originalURL.lastPathComponent,
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func trashItem(_ url: URL) -> DurableUndoDescriptor? {
        let parentURL = url.deletingLastPathComponent()
        guard let expectedIdentity = FileOperations.identity(of: url),
              let parentIdentity = FileOperations.identity(of: parentURL),
              let itemBookmark = try? FileAccessBookmark.capture(url) else { return nil }
        return .trashItem(
            item: itemBookmark,
            parentIdentity: PersistedFileIdentity(parentIdentity),
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func createdItem(
        outputURL: URL,
        parentURL: URL,
        snapshot: FileOperationSnapshot?
    ) -> DurableUndoDescriptor? {
        guard let snapshot,
              let parentIdentity = FileOperations.identity(of: parentURL),
              let outputBookmark = try? FileAccessBookmark.capture(outputURL),
              let parentBookmark = try? FileAccessBookmark.capture(parentURL) else { return nil }
        return .createdItem(
            output: outputBookmark,
            parent: parentBookmark,
            parentIdentity: PersistedFileIdentity(parentIdentity),
            outputName: outputURL.lastPathComponent,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }

    static func crossVolumeMove(
        originalURL: URL,
        originalBinURL: URL?,
        destinationURL: URL,
        destinationFolder: URL
    ) -> DurableUndoDescriptor? {
        guard let originalBinURL,
              let destinationSnapshot = FileOperations.operationSnapshot(of: destinationURL),
              let createdDestination = createdItem(
                outputURL: destinationURL,
                parentURL: destinationFolder,
                snapshot: destinationSnapshot
              ),
              let restoreOriginal = restoreBinnedItem(
                binItemURL: originalBinURL,
                to: originalURL
              ) else { return nil }
        return .grouped([createdDestination, restoreOriginal])
    }

    static func copyCreated(
        output: URL,
        source: URL,
        destinationFolder: URL,
        snapshot: FileOperationSnapshot?
    ) -> DurableUndoDescriptor? {
        guard let snapshot,
              let sourceIdentity = FileOperations.identity(of: source),
              let destinationIdentity = FileOperations.identity(of: destinationFolder),
              let outputBookmark = try? FileAccessBookmark.capture(output),
              let sourceBookmark = try? FileAccessBookmark.capture(source),
              let destinationBookmark = try? FileAccessBookmark.capture(destinationFolder) else {
            return nil
        }
        return .copyCreated(
            output: outputBookmark,
            source: sourceBookmark,
            sourceIdentity: PersistedFileIdentity(sourceIdentity),
            destinationFolder: destinationBookmark,
            destinationFolderIdentity: PersistedFileIdentity(destinationIdentity),
            outputName: output.lastPathComponent,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }
}

enum DurableUndoExecutionState: String, Codable, Equatable, Sendable {
    case ready
    case applying
    case needsReview
}

struct DurableUndoEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let label: String
    var direction: DurableUndoDirection
    var descriptor: DurableUndoDescriptor
    let createdAt: Date
    var updatedAt: Date
    // Optional to keep journals written by earlier versions decodable.
    var executionState: DurableUndoExecutionState?

    var effectiveExecutionState: DurableUndoExecutionState {
        executionState ?? .ready
    }
}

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

extension DurableUndoDescriptor {
    func makeUndoableOperation(label: String) -> UndoableOperation {
        UndoableOperation(label: label, durableDescriptor: self) {
            let inverse = try DurableUndoExecutor.apply(self)
            return inverse.makeUndoableOperation(label: label)
        }
    }
}

enum DurableUndoExecutor {
    static func apply(_ descriptor: DurableUndoDescriptor) throws -> DurableUndoDescriptor {
        switch descriptor {
        case .rename(let bookmark, let parentIdentity, let targetName, let expectedIdentity):
            return try applyRename(
                bookmark,
                parentIdentity: parentIdentity,
                targetName: targetName,
                expectedIdentity: expectedIdentity
            )
        case .move(
            let item, let itemParentIdentity, let parent, let parentIdentity, let targetName, let expectedIdentity
        ):
            return try applyMove(
                item,
                itemParentIdentity: itemParentIdentity,
                targetParent: parent,
                targetParentIdentity: parentIdentity,
                targetName: targetName,
                expectedIdentity: expectedIdentity
            )
        case .copyCreated(
            let output, let source, let sourceIdentity, let folder, let folderIdentity, let name, let snapshot
        ):
            return try applyCopyCreated(
                output,
                source: source,
                sourceIdentity: sourceIdentity,
                destinationFolder: folder,
                destinationFolderIdentity: folderIdentity,
                outputName: name,
                expectedSnapshot: snapshot
            )
        case .restoreBinnedCopy(
            let binItem, let source, let sourceIdentity, let folder, let folderIdentity, let name, let identity
        ):
            return try applyRestoreBinnedCopy(
                binItem,
                source: source,
                sourceIdentity: sourceIdentity,
                destinationFolder: folder,
                destinationFolderIdentity: folderIdentity,
                outputName: name,
                expectedIdentity: identity
            )
        case .restoreBinnedItem(
            let binItem, let parent, let parentIdentity, let name, let expectedIdentity
        ):
            return try applyRestoreBinnedItem(
                binItem,
                originalParent: parent,
                originalParentIdentity: parentIdentity,
                originalName: name,
                expectedIdentity: expectedIdentity
            )
        case .trashItem(let item, let parentIdentity, let expectedIdentity):
            return try applyTrashItem(
                item,
                parentIdentity: parentIdentity,
                expectedIdentity: expectedIdentity
            )
        case .createdItem(let output, let parent, let parentIdentity, let name, let snapshot):
            return try applyCreatedItem(
                output,
                parent: parent,
                parentIdentity: parentIdentity,
                outputName: name,
                expectedSnapshot: snapshot
            )
        case .restoreCreatedItemFromBin(let bin, let parent, let parentIdentity, let name, let identity):
            return try applyRestoreCreatedItemFromBin(
                bin,
                parent: parent,
                parentIdentity: parentIdentity,
                outputName: name,
                expectedIdentity: identity
            )
        case .grouped(let descriptors):
            return try applyGrouped(descriptors)
        }
    }

    private static func applyRename(
        _ bookmark: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let access = try bookmark.resolve()
        guard expectedIdentity.matches(access.url) else { throw DurableOperationError.itemChanged }
        guard parentIdentity.matchesStableContainer(access.url.deletingLastPathComponent()) else {
            throw DurableOperationError.destinationChanged
        }
        let previousName = access.url.lastPathComponent
        let renamed = try FileOperations().rename(access.url, to: targetName)
        guard let identity = FileOperations.identity(of: renamed),
              let newBookmark = try? FileAccessBookmark.capture(renamed) else {
            throw DurableOperationError.accessUnavailable
        }
        return .rename(
            item: newBookmark,
            parentIdentity: parentIdentity,
            targetName: previousName,
            expectedIdentity: PersistedFileIdentity(identity)
        )
    }

    private static func applyMove(
        _ itemBookmark: FileAccessBookmark,
        itemParentIdentity: PersistedFileIdentity?,
        targetParent: FileAccessBookmark,
        targetParentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let itemAccess = try itemBookmark.resolve()
        let parentAccess = try targetParent.resolve()
        guard expectedIdentity.matches(itemAccess.url) else { throw DurableOperationError.itemChanged }
        if let itemParentIdentity,
           !itemParentIdentity.matchesStableContainer(itemAccess.url.deletingLastPathComponent()) {
            throw DurableOperationError.destinationChanged
        }
        guard targetParentIdentity.matchesStableContainer(parentAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let oldParent = itemAccess.url.deletingLastPathComponent()
        guard let oldParentIdentity = FileOperations.identity(of: oldParent) else {
            throw DurableOperationError.accessUnavailable
        }
        let oldParentBookmark = try FileAccessBookmark.capture(oldParent)
        let oldName = itemAccess.url.lastPathComponent
        let destination = parentAccess.url.appendingPathComponent(targetName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations.moveWithoutReplacing(itemAccess.url, to: destination)
        guard let newIdentity = FileOperations.identity(of: destination),
              let newBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .move(
            item: newBookmark,
            itemParentIdentity: PersistedFileIdentity(targetParentIdentity),
            targetParent: oldParentBookmark,
            targetParentIdentity: PersistedFileIdentity(oldParentIdentity),
            targetName: oldName,
            expectedIdentity: PersistedFileIdentity(newIdentity)
        )
    }

    private static func applyCopyCreated(
        _ outputBookmark: FileAccessBookmark,
        source: FileAccessBookmark,
        sourceIdentity: PersistedFileIdentity,
        destinationFolder: FileAccessBookmark,
        destinationFolderIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    ) throws -> DurableUndoDescriptor {
        let outputAccess = try outputBookmark.resolve()
        let sourceAccess = try source.resolve()
        let folderAccess = try destinationFolder.resolve()
        guard expectedSnapshot.matches(outputAccess.url) else { throw DurableOperationError.itemChanged }
        guard sourceIdentity.matches(sourceAccess.url) else { throw DurableOperationError.sourceChanged }
        guard destinationFolderIdentity.matchesStableContainer(folderAccess.url),
              destinationFolderIdentity.matchesStableContainer(outputAccess.url.deletingLastPathComponent()) else {
            throw DurableOperationError.destinationChanged
        }
        guard let binURL = try FileOperations().trash(outputAccess.url),
              let binBookmark = try? FileAccessBookmark.capture(binURL),
              let binIdentity = FileOperations.identity(of: binURL) else {
            throw DurableOperationError.accessUnavailable
        }
        return .restoreBinnedCopy(
            binItem: binBookmark,
            source: source,
            sourceIdentity: sourceIdentity,
            destinationFolder: destinationFolder,
            destinationFolderIdentity: destinationFolderIdentity,
            outputName: outputName,
            expectedIdentity: PersistedFileIdentity(binIdentity)
        )
    }

    private static func applyRestoreBinnedCopy(
        _ binBookmark: FileAccessBookmark,
        source: FileAccessBookmark,
        sourceIdentity: PersistedFileIdentity,
        destinationFolder: FileAccessBookmark,
        destinationFolderIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let binAccess = try binBookmark.resolve()
        let sourceAccess = try source.resolve()
        let folderAccess = try destinationFolder.resolve()
        guard expectedIdentity.matches(binAccess.url) else { throw DurableOperationError.itemChanged }
        guard sourceIdentity.matches(sourceAccess.url) else { throw DurableOperationError.sourceChanged }
        guard destinationFolderIdentity.matchesStableContainer(folderAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let destination = folderAccess.url.appendingPathComponent(outputName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations().restoreFromBin(binAccess.url, to: destination)
        guard let snapshot = FileOperations.operationSnapshot(of: destination),
              let outputBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .copyCreated(
            output: outputBookmark,
            source: source,
            sourceIdentity: sourceIdentity,
            destinationFolder: destinationFolder,
            destinationFolderIdentity: destinationFolderIdentity,
            outputName: outputName,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }

    private static func applyRestoreBinnedItem(
        _ binBookmark: FileAccessBookmark,
        originalParent: FileAccessBookmark,
        originalParentIdentity: PersistedFileIdentity,
        originalName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let binAccess = try binBookmark.resolve()
        let parentAccess = try originalParent.resolve()
        guard expectedIdentity.matches(binAccess.url) else { throw DurableOperationError.itemChanged }
        guard originalParentIdentity.matchesStableContainer(parentAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let destination = parentAccess.url.appendingPathComponent(originalName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations().restoreFromBin(binAccess.url, to: destination)
        guard let restoredIdentity = FileOperations.identity(of: destination),
              let restoredBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .trashItem(
            item: restoredBookmark,
            parentIdentity: originalParentIdentity,
            expectedIdentity: PersistedFileIdentity(restoredIdentity)
        )
    }

    private static func applyCreatedItem(
        _ outputBookmark: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    ) throws -> DurableUndoDescriptor {
        let outputAccess = try outputBookmark.resolve()
        let parentAccess = try parent.resolve()
        guard expectedSnapshot.matches(outputAccess.url) else { throw DurableOperationError.itemChanged }
        guard parentIdentity.matchesStableContainer(parentAccess.url),
              parentIdentity.matchesStableContainer(outputAccess.url.deletingLastPathComponent()) else {
            throw DurableOperationError.destinationChanged
        }
        guard let binURL = try FileOperations().trash(outputAccess.url),
              let binIdentity = FileOperations.identity(of: binURL),
              let binBookmark = try? FileAccessBookmark.capture(binURL) else {
            throw DurableOperationError.accessUnavailable
        }
        return .restoreCreatedItemFromBin(
            binItem: binBookmark,
            parent: parent,
            parentIdentity: parentIdentity,
            outputName: outputName,
            expectedIdentity: PersistedFileIdentity(binIdentity)
        )
    }

    private static func applyRestoreCreatedItemFromBin(
        _ binBookmark: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let binAccess = try binBookmark.resolve()
        let parentAccess = try parent.resolve()
        guard expectedIdentity.matches(binAccess.url) else { throw DurableOperationError.itemChanged }
        guard parentIdentity.matchesStableContainer(parentAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let destination = parentAccess.url.appendingPathComponent(outputName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations().restoreFromBin(binAccess.url, to: destination)
        guard let snapshot = FileOperations.operationSnapshot(of: destination),
              let outputBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .createdItem(
            output: outputBookmark,
            parent: parent,
            parentIdentity: parentIdentity,
            outputName: outputName,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }

    private static func applyTrashItem(
        _ itemBookmark: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let itemAccess = try itemBookmark.resolve()
        guard expectedIdentity.matches(itemAccess.url) else { throw DurableOperationError.itemChanged }
        let parentURL = itemAccess.url.deletingLastPathComponent()
        guard parentIdentity.matchesStableContainer(parentURL) else { throw DurableOperationError.destinationChanged }
        guard let binURL = try FileOperations().trash(itemAccess.url),
              let binIdentity = FileOperations.identity(of: binURL),
              let binBookmark = try? FileAccessBookmark.capture(binURL),
              let parentBookmark = try? FileAccessBookmark.capture(parentURL) else {
            throw DurableOperationError.accessUnavailable
        }
        return .restoreBinnedItem(
            binItem: binBookmark,
            originalParent: parentBookmark,
            originalParentIdentity: parentIdentity,
            originalName: itemAccess.url.lastPathComponent,
            expectedIdentity: PersistedFileIdentity(binIdentity)
        )
    }

    private static func applyGrouped(_ descriptors: [DurableUndoDescriptor]) throws -> DurableUndoDescriptor {
        var inverses: [DurableUndoDescriptor] = []
        do {
            for descriptor in descriptors {
                inverses.append(try apply(descriptor))
            }
        } catch {
            for inverse in inverses.reversed() {
                _ = try? apply(inverse)
            }
            throw error
        }
        return .grouped(Array(inverses.reversed()))
    }
}
