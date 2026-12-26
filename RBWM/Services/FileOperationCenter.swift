import Foundation
import Observation

enum FileOperationState: Equatable, Sendable {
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

    var fractionCompleted: Double {
        guard total > 0 else { return 1 }
        return Double(processed) / Double(total)
    }
}

/// Coordinates sequential multi-item jobs. Cancellation is honored between items, so an
/// individual filesystem primitive is never interrupted halfway through a copy or rename.
@MainActor @Observable
final class FileOperationCenter {
    private(set) var progress: FileOperationProgress?
    @ObservationIgnored private var cancellationRequested = false
    @ObservationIgnored private var pauseRequested = false
    @ObservationIgnored private var resumeWaiter: CheckedContinuation<Void, Never>?

    @discardableResult
    func runBatch(
        title: String,
        items: [URL],
        operation: @escaping @MainActor (URL) async throws -> Void
    ) async -> Bool {
        guard progress?.state != .running, progress?.state != .paused, progress?.state != .cancelling else { return false }
        let id = UUID()
        var completed = 0
        var processed = 0
        var failures: [String] = []
        cancellationRequested = false
        pauseRequested = false
        progress = FileOperationProgress(
            id: id, title: title, completed: 0, processed: 0, total: items.count, state: .running
        )

        for item in items {
            await waitUntilResumed()
            if cancellationRequested { break }
            do {
                try await operation(item)
                completed += 1
            } catch {
                failures.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
            processed += 1
            let currentState: FileOperationState = cancellationRequested
                ? .cancelling
                : pauseRequested ? .paused : .running
            progress = FileOperationProgress(
                id: id, title: title, completed: completed, processed: processed, total: items.count, state: currentState
            )
        }

        let finalState: FileOperationState
        if cancellationRequested && processed < items.count {
            finalState = failures.isEmpty
                ? .cancelled
                : .cancelledWithErrors(failures.joined(separator: "\n"))
        } else if failures.isEmpty {
            finalState = .completed
        } else {
            finalState = .completedWithErrors(failures.joined(separator: "\n"))
        }
        progress = FileOperationProgress(
            id: id, title: title, completed: completed, processed: processed, total: items.count, state: finalState
        )
        return true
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
            processed: progress.processed, total: progress.total, state: .paused
        )
    }

    func resumeCurrent() {
        guard progress?.state == .paused else { return }
        pauseRequested = false
        guard let progress else { return }
        self.progress = FileOperationProgress(
            id: progress.id, title: progress.title, completed: progress.completed,
            processed: progress.processed, total: progress.total, state: .running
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
            processed: progress.processed, total: progress.total, state: .cancelling
        )
    }

    func dismiss() {
        guard progress?.state != .running, progress?.state != .paused, progress?.state != .cancelling else { return }
        progress = nil
    }
}
