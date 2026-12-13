import Foundation
import Observation

enum FileOperationState: Equatable, Sendable {
    case running
    case cancelling
    case completed
    case cancelled
    case completedWithErrors(String)
}

struct FileOperationProgress: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let completed: Int
    let total: Int
    let state: FileOperationState

    var fractionCompleted: Double {
        guard total > 0 else { return 1 }
        return Double(completed) / Double(total)
    }
}

/// Coordinates sequential multi-item jobs. Cancellation is honored between items, so an
/// individual filesystem primitive is never interrupted halfway through a copy or rename.
@MainActor @Observable
final class FileOperationCenter {
    private(set) var progress: FileOperationProgress?
    private var cancellationRequested = false

    func runBatch(
        title: String,
        items: [URL],
        operation: @escaping @MainActor (URL) async throws -> Void
    ) async {
        guard progress?.state != .running, progress?.state != .cancelling else { return }
        let id = UUID()
        var completed = 0
        var failures: [String] = []
        cancellationRequested = false
        progress = FileOperationProgress(
            id: id, title: title, completed: 0, total: items.count, state: .running
        )

        for item in items {
            if cancellationRequested { break }
            do {
                try await operation(item)
                completed += 1
            } catch {
                failures.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
            progress = FileOperationProgress(
                id: id, title: title, completed: completed, total: items.count, state: .running
            )
        }

        let finalState: FileOperationState
        if cancellationRequested {
            finalState = .cancelled
        } else if failures.isEmpty {
            finalState = .completed
        } else {
            finalState = .completedWithErrors(failures.joined(separator: "\n"))
        }
        progress = FileOperationProgress(
            id: id, title: title, completed: completed, total: items.count, state: finalState
        )
    }

    func cancelCurrent() {
        guard progress?.state == .running else { return }
        cancellationRequested = true
        guard let progress else { return }
        self.progress = FileOperationProgress(
            id: progress.id, title: progress.title, completed: progress.completed,
            total: progress.total, state: .cancelling
        )
    }

    func dismiss() {
        guard progress?.state != .running, progress?.state != .cancelling else { return }
        progress = nil
    }
}
