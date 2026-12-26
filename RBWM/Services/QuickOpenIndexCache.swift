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
    }

    static let shared = QuickOpenIndexCache()

    private struct Entry: Sendable {
        let fingerprint: QuickOpenIndexCacheFingerprint
        let paths: [String]
    }

    private var entries: [String: Entry] = [:]
    private var hitCount = 0
    private var buildCount = 0

    func paths(for repositoryPath: String, fingerprint: QuickOpenIndexCacheFingerprint) -> [String]? {
        guard let entry = entries[repositoryPath], entry.fingerprint == fingerprint else { return nil }
        hitCount += 1
        return entry.paths
    }

    func store(_ paths: [String], for repositoryPath: String, fingerprint: QuickOpenIndexCacheFingerprint) {
        entries[repositoryPath] = Entry(fingerprint: fingerprint, paths: paths)
        buildCount += 1
    }

    func invalidate(repositoryPath: String? = nil) {
        if let repositoryPath { entries.removeValue(forKey: repositoryPath) } else { entries.removeAll() }
    }

    func metrics() -> Metrics { Metrics(hits: hitCount, builds: buildCount) }
}
