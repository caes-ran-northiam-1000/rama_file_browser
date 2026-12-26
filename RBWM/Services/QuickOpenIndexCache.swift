import Foundation

/// Fingerprint for the tracked Git index. Untracked paths are deliberately refreshed on each query.
struct QuickOpenIndexCacheFingerprint: Equatable, Sendable {
    let exists: Bool
    let modifiedAt: Date?
    let size: UInt64
    let fileNumber: UInt64
}

/// Stores only the stable tracked-path portion of Quick Open. Git still enumerates untracked paths
/// on each query, so newly created files and changed ignore rules are reflected immediately.
actor QuickOpenIndexCache {
    struct Metrics: Equatable, Sendable {
        let hits: Int
        let builds: Int
        let cachedRepositories: Int
    }

    static let shared = QuickOpenIndexCache()
    static let maximumCachedRepositories = 16

    private struct Entry: Sendable {
        let fingerprint: QuickOpenIndexCacheFingerprint
        let paths: [String]
        var lastAccess: UInt64
    }

    private var entries: [String: Entry] = [:]
    private var hitCount = 0
    private var buildCount = 0
    private var accessSequence: UInt64 = 0

    func paths(for repositoryPath: String, fingerprint: QuickOpenIndexCacheFingerprint) -> [String]? {
        guard var entry = entries[repositoryPath], entry.fingerprint == fingerprint else { return nil }
        accessSequence &+= 1
        entry.lastAccess = accessSequence
        entries[repositoryPath] = entry
        hitCount += 1
        return entry.paths
    }

    func store(_ paths: [String], for repositoryPath: String, fingerprint: QuickOpenIndexCacheFingerprint) {
        accessSequence &+= 1
        entries[repositoryPath] = Entry(
            fingerprint: fingerprint,
            paths: paths,
            lastAccess: accessSequence
        )
        buildCount += 1
        evictLeastRecentlyUsedEntries()
    }

    func invalidate(repositoryPath: String? = nil) {
        if let repositoryPath {
            entries.removeValue(forKey: repositoryPath)
        } else {
            entries.removeAll()
        }
    }

    func metrics() -> Metrics {
        Metrics(hits: hitCount, builds: buildCount, cachedRepositories: entries.count)
    }

    private func evictLeastRecentlyUsedEntries() {
        while entries.count > Self.maximumCachedRepositories {
            guard let oldest = entries.min(by: {
                $0.value.lastAccess < $1.value.lastAccess
            })?.key else { return }
            entries.removeValue(forKey: oldest)
        }
    }
}
