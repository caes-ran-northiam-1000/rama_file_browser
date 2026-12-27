import Foundation

/// Coalesces simultaneous repository status requests and caches short-lived snapshots so
/// tabs/windows browsing the same worktree do not launch redundant Git processes.
actor GitRepositoryStateBroker {
    static let shared = GitRepositoryStateBroker()
    private struct CachedStatus {
        let value: GitStatus?
        let storedAt: Date
    }

    private var cache: [String: CachedStatus] = [:]
    private var inFlight: [String: Task<GitStatus?, Error>] = [:]
    private let cacheLifetime: TimeInterval

    init(cacheLifetime: TimeInterval = 1.5) {
        self.cacheLifetime = max(0, cacheLifetime)
    }

    func status(for folder: URL, overridePath: String? = nil, forceRefresh: Bool = false) async throws -> GitStatus? {
        let root = folder.standardizedFileURL.path
        let key = root + "|" + (overridePath ?? "")
        if !forceRefresh, let cached = cache[key],
           Date().timeIntervalSince(cached.storedAt) <= cacheLifetime {
            return cached.value
        }
        if let existing = inFlight[key] {
            return try await existing.value
        }

        let task = Task.detached(priority: .utility) {
            try await GitService().status(for: folder, overridePath: overridePath)
        }
        inFlight[key] = task
        do {
            let value = try await task.value
            cache[key] = CachedStatus(value: value, storedAt: Date())
            inFlight.removeValue(forKey: key)
            return value
        } catch {
            inFlight.removeValue(forKey: key)
            throw error
        }
    }

    func invalidate(folder: URL? = nil) {
        guard let folder else {
            cache.removeAll()
            return
        }
        let path = folder.standardizedFileURL.path + "|"
        cache = cache.filter { !$0.key.hasPrefix(path) }
    }
}
