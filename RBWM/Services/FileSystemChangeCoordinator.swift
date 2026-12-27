import Foundation

struct FileSystemChangeEvent: Equatable, Sendable {
    let directory: URL
    let sources: Set<String>
    let occurredAt: Date
}

/// Normalizes watcher notifications, fingerprint polling and app-originated changes.
/// Multiple windows subscribe to one coalesced event stream instead of each independently
/// interpreting every low-level filesystem notification.
actor FileSystemChangeCoordinator {
    static let shared = FileSystemChangeCoordinator()
    static let debounceNanoseconds: UInt64 = 250_000_000

    private struct PendingChange {
        let directory: URL
        var sources: Set<String>
        var task: Task<Void, Never>?
    }

    private var continuations: [UUID: AsyncStream<FileSystemChangeEvent>.Continuation] = [:]
    private var pending: [String: PendingChange] = [:]

    func events() -> AsyncStream<FileSystemChangeEvent> {
        let id = UUID()
        let pair = AsyncStream<FileSystemChangeEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
        continuations[id] = pair.continuation
        pair.continuation.onTermination = { @Sendable [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return pair.stream
    }

    func publish(_ directory: URL, source: String) {
        let normalized = directory.standardizedFileURL
        let key = normalized.path
        var change = pending[key] ?? PendingChange(directory: normalized, sources: [], task: nil)
        change.sources.insert(String(source.prefix(80)))
        change.task?.cancel()
        change.task = Task.detached { [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.debounceNanoseconds)
            } catch {
                return
            }
            await self?.flush(path: key)
        }
        pending[key] = change
    }

    func finish() {
        let keys = Array(pending.keys)
        for key in keys { flush(path: key) }
    }

    private func flush(path: String) {
        guard let change = pending.removeValue(forKey: path) else { return }
        let event = FileSystemChangeEvent(
            directory: change.directory,
            sources: change.sources,
            occurredAt: Date()
        )
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }

    private func removeSubscriber(_ id: UUID) {
        continuations.removeValue(forKey: id)
    }
}
