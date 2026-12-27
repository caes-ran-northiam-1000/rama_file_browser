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
    var startedAt: Date = Date()

    var fractionCompleted: Double {
        if state == .preparing { return 0 }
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

/// Serializes file-operation batches per window. New requests join the queue rather than
/// being rejected while a previous batch is active. Pause/cancel checkpoints occur only
/// between complete filesystem items, never inside an atomic primitive.
@MainActor @Observable
final class FileOperationCenter {
    private struct PendingBatch {
        let title: String
        let items: [URL]
        let operation: @MainActor (URL) async throws -> Void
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

    /// Enqueues a batch and returns its own terminal snapshot, even if a later batch starts immediately.
    func runBatch(
        title: String,
        items: [URL],
        operation: @escaping @MainActor (URL) async throws -> Void
    ) async -> FileOperationProgress {
        await withCheckedContinuation { continuation in
            pending.append(PendingBatch(
                title: title,
                items: items,
                operation: operation,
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
            let result = await executeBatch(title: batch.title, items: batch.items, operation: batch.operation)
            batch.continuation.resume(returning: result)
        }
        isDrainingQueue = false
        refreshQueuedTitles()
    }

    private struct BatchPreparation {
        let byteEstimates: [URL: Int64]
        let bytesTotal: Int64
    }

    private func executeBatch(
        title: String,
        items: [URL],
        operation: @MainActor (URL) async throws -> Void
    ) async -> FileOperationProgress {
        let id = UUID()
        let startedAt = Date()
        var completed = 0
        var processed = 0
        var bytesProcessed: Int64 = 0
        var failures: [String] = []
        cancellationRequested = false
        pauseRequested = false
        resumeWaiter = nil

        let preparation = await prepareBatch(
            id: id,
            title: title,
            items: items,
            startedAt: startedAt
        )
        for item in items {
            await waitUntilResumed()
            if cancellationRequested { break }
            do {
                try await operation(item)
                completed += 1
                bytesProcessed = saturatedAdd(bytesProcessed, preparation.byteEstimates[item] ?? 0)
            } catch {
                failures.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
            processed += 1
            publishProgress(
                id: id,
                title: title,
                completed: completed,
                processed: processed,
                total: items.count,
                state: currentOperationState,
                bytesProcessed: bytesProcessed,
                bytesTotal: preparation.bytesTotal,
                startedAt: startedAt
            )
        }

        let result = FileOperationProgress(
            id: id,
            title: title,
            completed: completed,
            processed: processed,
            total: items.count,
            state: completionState(processed: processed, total: items.count, failures: failures),
            bytesProcessed: bytesProcessed,
            bytesTotal: preparation.bytesTotal,
            startedAt: startedAt
        )
        progress = result
        persistProgress()
        return result
    }

    private var currentOperationState: FileOperationState {
        if cancellationRequested { return .cancelling }
        return pauseRequested ? .paused : .running
    }

    private func prepareBatch(
        id: UUID,
        title: String,
        items: [URL],
        startedAt: Date
    ) async -> BatchPreparation {
        publishProgress(
            id: id,
            title: title,
            completed: 0,
            processed: 0,
            total: items.count,
            state: .preparing,
            bytesProcessed: 0,
            bytesTotal: 0,
            startedAt: startedAt
        )
        // Directory sizing runs away from the main actor and does not follow symlinks.
        let estimates = await FileTransferEstimator.estimateBytes(for: items)
        let total = estimates.values.reduce(Int64(0)) { saturatedAdd($0, $1) }
        publishProgress(
            id: id,
            title: title,
            completed: 0,
            processed: 0,
            total: items.count,
            state: .running,
            bytesProcessed: 0,
            bytesTotal: total,
            startedAt: startedAt
        )
        return BatchPreparation(byteEstimates: estimates, bytesTotal: total)
    }

    private func publishProgress(
        id: UUID,
        title: String,
        completed: Int,
        processed: Int,
        total: Int,
        state: FileOperationState,
        bytesProcessed: Int64,
        bytesTotal: Int64,
        startedAt: Date
    ) {
        progress = FileOperationProgress(
            id: id,
            title: title,
            completed: completed,
            processed: processed,
            total: total,
            state: state,
            bytesProcessed: bytesProcessed,
            bytesTotal: bytesTotal,
            startedAt: startedAt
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
            bytesProcessed: progress.bytesProcessed, bytesTotal: progress.bytesTotal, startedAt: progress.startedAt
        )
    }

    func resumeCurrent() {
        guard progress?.state == .paused else { return }
        pauseRequested = false
        guard let progress else { return }
        self.progress = FileOperationProgress(
            id: progress.id, title: progress.title, completed: progress.completed,
            processed: progress.processed, total: progress.total, state: .running,
            bytesProcessed: progress.bytesProcessed, bytesTotal: progress.bytesTotal, startedAt: progress.startedAt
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
            bytesProcessed: progress.bytesProcessed, bytesTotal: progress.bytesTotal, startedAt: progress.startedAt
        )
    }

    func dismiss() {
        guard progress?.state != .preparing, progress?.state != .running,
              progress?.state != .paused, progress?.state != .cancelling else { return }
        progress = nil
    }

    private func persistProgress() {
        guard let progress else { return }
        Task {
            try? await OperationHistoryStore.shared.record(progress)
        }
    }
}
