import Foundation
import Observation

enum FileOperationState: Equatable, Sendable {
    case preparing
    case running
    case paused
    case cancelling
    case completed
    case cancelled
    case cancelledWithErrors(String)
    case completedWithErrors(String)
}

struct FileOperationProgress: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let completed: Int
    let processed: Int
    let total: Int
    let state: FileOperationState
    var bytesProcessed: Int64 = 0
    var bytesTotal: Int64 = 0
    var currentItem: String?
    var failedItemCount: Int = 0
    var startedAt: Date = Date()

    var fractionCompleted: Double {
        if state == .preparing { return 0 }
        if state == .completed { return 1 }
        if case .completedWithErrors = state { return 1 }
        if bytesTotal > 0 {
            return min(1, Double(max(0, bytesProcessed)) / Double(bytesTotal))
        }
        guard total > 0 else { return 1 }
        return Double(processed) / Double(total)
    }

    /// Failure details belong to this batch's immutable completion snapshot, not shared live UI state.
    var errorMessage: String? {
        switch state {
        case .cancelledWithErrors(let message), .completedWithErrors(let message):
            message
        default:
            nil
        }
    }
}

/// Serializes file-operation batches across the entire application. Every browser window
/// observes the same active job and submits work to the same FIFO queue. Pause/cancel
/// checkpoints occur between complete filesystem items, never inside an atomic primitive.
@MainActor @Observable
final class FileOperationCenter {
    static let shared = FileOperationCenter()
    private struct PendingBatch {
        let title: String
        let items: [URL]
        let operation: @MainActor (URL) async throws -> Void
        let byteOperation: (@MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void)?
        let bytesTotalOverride: Int64?
        let allowsRetry: Bool
        let continuation: CheckedContinuation<FileOperationProgress, Never>
    }

    private(set) var progress: FileOperationProgress?
    private(set) var queuedTitles: [String] = []
    var queuedCount: Int { queuedTitles.count }

    @ObservationIgnored private var pending: [PendingBatch] = []
    @ObservationIgnored private var isDrainingQueue = false
    @ObservationIgnored private var cancellationRequested = false
    @ObservationIgnored private var pauseRequested = false
    @ObservationIgnored private var resumeWaiter: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var retryBatch: RetryBatch?
    @ObservationIgnored private var lastHistoryCheckpointAt = Date.distantPast

    var retryableFailedItemCount: Int { retryBatch?.items.count ?? 0 }

    /// Requeues only failed items from the most recent failed operation. The operation closure
    /// remains retained by this shared center for the lifetime of the application process.
    func retryFailedItems() {
        guard let retryBatch else { return }
        self.retryBatch = nil
        Task {
            _ = await enqueue(
                title: "Retrying \(retryBatch.title)",
                items: retryBatch.items,
                operation: retryBatch.operation,
                byteOperation: retryBatch.byteOperation,
                bytesTotalOverride: nil,
                allowsRetry: true
            )
        }
    }

    /// Enqueues a batch and returns its own terminal snapshot, even if a later batch starts immediately.
    func runBatch(
        title: String,
        items: [URL],
        operation: @escaping @MainActor (URL) async throws -> Void
    ) async -> FileOperationProgress {
        await enqueue(
            title: title,
            items: items,
            operation: operation,
            byteOperation: nil,
            bytesTotalOverride: nil,
            allowsRetry: false
        )
    }

    /// Enqueues a transfer that reports positive byte deltas while its staged copy is in progress.
    func runBatchWithByteProgress(
        title: String,
        items: [URL],
        bytesTotal: Int64,
        retryFailedItems: Bool = true,
        operation: @escaping @MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void
    ) async -> FileOperationProgress {
        await enqueue(
            title: title,
            items: items,
            operation: { _ in },
            byteOperation: operation,
            bytesTotalOverride: max(0, bytesTotal),
            allowsRetry: retryFailedItems
        )
    }

    private func enqueue(
        title: String,
        items: [URL],
        operation: @escaping @MainActor (URL) async throws -> Void,
        byteOperation: (@MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void)?,
        bytesTotalOverride: Int64?,
        allowsRetry: Bool
    ) async -> FileOperationProgress {
        await withCheckedContinuation { continuation in
            pending.append(PendingBatch(
                title: title,
                items: items,
                operation: operation,
                byteOperation: byteOperation,
                bytesTotalOverride: bytesTotalOverride,
                allowsRetry: allowsRetry,
                continuation: continuation
            ))
            refreshQueuedTitles()
            guard !isDrainingQueue else { return }
            isDrainingQueue = true
            Task { await drainQueue() }
        }
    }

    private func refreshQueuedTitles() {
        queuedTitles = pending.map(\.title)
    }

    private func drainQueue() async {
        while !pending.isEmpty {
            let batch = pending.removeFirst()
            refreshQueuedTitles()
            let result = await executeBatch(
                title: batch.title,
                items: batch.items,
                operation: batch.operation,
                byteOperation: batch.byteOperation,
                bytesTotalOverride: batch.bytesTotalOverride,
                allowsRetry: batch.allowsRetry
            )
            batch.continuation.resume(returning: result)
        }
        isDrainingQueue = false
        refreshQueuedTitles()
    }

    private struct BatchPreparation {
        let byteEstimates: [URL: Int64]
        let bytesTotal: Int64
    }

    private struct BatchContext {
        let id: UUID
        let title: String
        let items: [URL]
        let operation: @MainActor (URL) async throws -> Void
        let preparation: BatchPreparation
        let startedAt: Date
        let byteOperation: (@MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void)?
        let allowsRetry: Bool
    }

    private struct BatchOutcome {
        var completed = 0
        var processed = 0
        var bytesProcessed: Int64 = 0
        var failures: [String] = []
        var failedItems: [URL] = []
    }

    private struct RetryBatch {
        let title: String
        let items: [URL]
        let operation: @MainActor (URL) async throws -> Void
        let byteOperation: (@MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void)?
    }

    private struct ProgressUpdate {
        let id: UUID
        let title: String
        let completed: Int
        let processed: Int
        let total: Int
        let state: FileOperationState
        let bytesProcessed: Int64
        let bytesTotal: Int64
        let startedAt: Date
        var currentItem: String?
        var failedItemCount: Int = 0
    }

    private func executeBatch(
        title: String,
        items: [URL],
        operation: @MainActor (URL) async throws -> Void,
        byteOperation: (@MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void)?,
        bytesTotalOverride: Int64?,
        allowsRetry: Bool
    ) async -> FileOperationProgress {
        let id = UUID()
        let startedAt = Date()
        if !title.hasPrefix("Retrying ") { retryBatch = nil }
        cancellationRequested = false
        pauseRequested = false
        resumeWaiter = nil

        let preparation = await prepareBatch(
            id: id,
            title: title,
            items: items,
            startedAt: startedAt,
            bytesTotalOverride: bytesTotalOverride
        )
        let context = BatchContext(
            id: id,
            title: title,
            items: items,
            operation: operation,
            preparation: preparation,
            startedAt: startedAt,
            byteOperation: byteOperation,
            allowsRetry: allowsRetry
        )
        let outcome = await processItems(context)
        return finishBatch(context, outcome: outcome)
    }

    private func finishBatch(_ context: BatchContext, outcome: BatchOutcome) -> FileOperationProgress {
        let result = FileOperationProgress(
            id: context.id,
            title: context.title,
            completed: outcome.completed,
            processed: outcome.processed,
            total: context.items.count,
            state: completionState(
                processed: outcome.processed,
                total: context.items.count,
                failures: outcome.failures
            ),
            bytesProcessed: outcome.bytesProcessed,
            bytesTotal: context.preparation.bytesTotal,
            failedItemCount: outcome.failedItems.count,
            startedAt: context.startedAt
        )
        if outcome.failedItems.isEmpty {
            if context.title.hasPrefix("Retrying ") { retryBatch = nil }
        } else if context.allowsRetry, let byteOperation = context.byteOperation {
            let retryTitle = context.title.hasPrefix("Retrying ")
                ? String(context.title.dropFirst("Retrying ".count))
                : context.title
            retryBatch = RetryBatch(
                title: retryTitle,
                items: outcome.failedItems,
                operation: context.operation,
                byteOperation: byteOperation
            )
        }
        progress = result
        persistProgress()
        return result
    }

    private func processItems(_ context: BatchContext) async -> BatchOutcome {
        var outcome = BatchOutcome()
        for item in context.items {
            await waitUntilResumed()
            if cancellationRequested { break }
            do {
                if let byteOperation = context.byteOperation {
                    try await processByteOperation(byteOperation, item: item, context: context) { delta in
                        outcome.bytesProcessed = saturatedAdd(outcome.bytesProcessed, delta)
                        publishProgress(ProgressUpdate(
                            id: context.id,
                            title: context.title,
                            completed: outcome.completed,
                            processed: outcome.processed,
                            total: context.items.count,
                            state: currentOperationState,
                            bytesProcessed: outcome.bytesProcessed,
                            bytesTotal: context.preparation.bytesTotal,
                            startedAt: context.startedAt,
                            currentItem: item.lastPathComponent,
                            failedItemCount: outcome.failedItems.count
                        ))
                    }
                } else {
                    try await context.operation(item)
                    outcome.bytesProcessed = saturatedAdd(
                        outcome.bytesProcessed,
                        context.preparation.byteEstimates[item] ?? 0
                    )
                }
                outcome.completed += 1
            } catch {
                outcome.failedItems.append(item)
                outcome.failures.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
            outcome.processed += 1
            publishProgress(ProgressUpdate(
                id: context.id,
                title: context.title,
                completed: outcome.completed,
                processed: outcome.processed,
                total: context.items.count,
                state: currentOperationState,
                bytesProcessed: outcome.bytesProcessed,
                bytesTotal: context.preparation.bytesTotal,
                startedAt: context.startedAt,
                currentItem: nil,
                failedItemCount: outcome.failedItems.count
            ))
        }
        return outcome
    }

    private func processByteOperation(
        _ operation: @escaping @MainActor (URL, @Sendable (Int64) -> Void) async throws -> Void,
        item: URL,
        context: BatchContext,
        onByteDelta: @escaping @MainActor (Int64) -> Void
    ) async throws {
        let (stream, continuation) = AsyncStream<Int64>.makeStream()
        let worker = Task { @MainActor in
            defer { continuation.finish() }
            try await operation(item) { delta in
                if delta > 0 { continuation.yield(delta) }
            }
        }
        for await delta in stream where delta > 0 {
            onByteDelta(delta)
        }
        try await worker.value
    }

    private var currentOperationState: FileOperationState {
        if cancellationRequested { return .cancelling }
        return pauseRequested ? .paused : .running
    }

    private func prepareBatch(
        id: UUID,
        title: String,
        items: [URL],
        startedAt: Date,
        bytesTotalOverride: Int64?
    ) async -> BatchPreparation {
        publishProgress(ProgressUpdate(
            id: id,
            title: title,
            completed: 0,
            processed: 0,
            total: items.count,
            state: .preparing,
            bytesProcessed: 0,
            bytesTotal: 0,
            startedAt: startedAt
        ))
        // Directory sizing runs away from the main actor and does not follow symlinks.
        let estimates = bytesTotalOverride == nil
            ? await FileTransferEstimator.estimateBytes(for: items)
            : [:]
        let total = bytesTotalOverride ?? estimates.values.reduce(Int64(0)) { saturatedAdd($0, $1) }
        publishProgress(ProgressUpdate(
            id: id,
            title: title,
            completed: 0,
            processed: 0,
            total: items.count,
            state: .running,
            bytesProcessed: 0,
            bytesTotal: total,
            startedAt: startedAt
        ))
        return BatchPreparation(byteEstimates: estimates, bytesTotal: total)
    }

    private func publishProgress(_ update: ProgressUpdate) {
        progress = FileOperationProgress(
            id: update.id,
            title: update.title,
            completed: update.completed,
            processed: update.processed,
            total: update.total,
            state: update.state,
            bytesProcessed: update.bytesProcessed,
            bytesTotal: update.bytesTotal,
            currentItem: update.currentItem,
            failedItemCount: update.failedItemCount,
            startedAt: update.startedAt
        )
        persistProgress()
    }

    private func completionState(processed: Int, total: Int, failures: [String]) -> FileOperationState {
        if cancellationRequested && processed < total {
            return failures.isEmpty
                ? .cancelled
                : .cancelledWithErrors(failures.joined(separator: "\n"))
        }
        return failures.isEmpty
            ? .completed
            : .completedWithErrors(failures.joined(separator: "\n"))
    }

    private func saturatedAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }

    private func waitUntilResumed() async {
        guard pauseRequested, !cancellationRequested else { return }
        await withCheckedContinuation { continuation in
            if !pauseRequested || cancellationRequested {
                continuation.resume()
            } else {
                resumeWaiter = continuation
            }
        }
    }

    func pauseCurrent() {
        guard progress?.state == .running else { return }
        pauseRequested = true
        guard let progress else { return }
        self.progress = FileOperationProgress(
            id: progress.id, title: progress.title, completed: progress.completed,
            processed: progress.processed, total: progress.total, state: .paused,
            bytesProcessed: progress.bytesProcessed, bytesTotal: progress.bytesTotal,
            currentItem: progress.currentItem, failedItemCount: progress.failedItemCount,
            startedAt: progress.startedAt
        )
    }

    func resumeCurrent() {
        guard progress?.state == .paused else { return }
        pauseRequested = false
        guard let progress else { return }
        self.progress = FileOperationProgress(
            id: progress.id, title: progress.title, completed: progress.completed,
            processed: progress.processed, total: progress.total, state: .running,
            bytesProcessed: progress.bytesProcessed, bytesTotal: progress.bytesTotal,
            currentItem: progress.currentItem, failedItemCount: progress.failedItemCount,
            startedAt: progress.startedAt
        )
        resumeWaiter?.resume()
        resumeWaiter = nil
    }

    func cancelCurrent() {
        guard progress?.state == .running || progress?.state == .paused else { return }
        cancellationRequested = true
        pauseRequested = false
        resumeWaiter?.resume()
        resumeWaiter = nil
        guard let progress else { return }
        self.progress = FileOperationProgress(
            id: progress.id, title: progress.title, completed: progress.completed,
            processed: progress.processed, total: progress.total, state: .cancelling,
            bytesProcessed: progress.bytesProcessed, bytesTotal: progress.bytesTotal,
            currentItem: progress.currentItem, failedItemCount: progress.failedItemCount,
            startedAt: progress.startedAt
        )
    }

    func dismiss() {
        guard progress?.state != .preparing, progress?.state != .running,
              progress?.state != .paused, progress?.state != .cancelling else { return }
        progress = nil
    }

    private func persistProgress() {
        guard let progress else { return }
        let isTerminal: Bool
        switch progress.state {
        case .completed, .cancelled, .cancelledWithErrors, .completedWithErrors:
            isTerminal = true
        default:
            isTerminal = false
        }
        let now = Date()
        guard isTerminal || now.timeIntervalSince(lastHistoryCheckpointAt) >= 0.5 else { return }
        lastHistoryCheckpointAt = now
        Task {
            try? await OperationHistoryStore.shared.record(progress)
        }
    }
}
