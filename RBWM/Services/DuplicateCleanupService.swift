import Foundation

enum DuplicateRetentionPolicy: String, CaseIterable, Codable, Equatable, Sendable {
    case oldest
    case newest
    case shortestPath
}

struct DuplicateCleanupRemoval: Sendable, Equatable {
    let url: URL
    let expectedIdentity: FileIdentity
    let expectedDigest: String
    let expectedSize: Int64
}

struct DuplicateCleanupGroup: Sendable, Equatable, Identifiable {
    let digest: String
    let keepURL: URL
    let removals: [DuplicateCleanupRemoval]
    var id: String { digest }
}

struct DuplicateCleanupPlan: Sendable, Equatable {
    let groups: [DuplicateCleanupGroup]
    var removalCount: Int { groups.reduce(0) { $0 + $1.removals.count } }
    var estimatedReclaimedBytes: Int64 {
        groups.reduce(Int64(0)) { total, group in
            group.removals.reduce(total) { partial, item in
                let (sum, overflow) = partial.addingReportingOverflow(item.expectedSize)
                return overflow ? Int64.max : sum
            }
        }
    }
}

struct DuplicateCleanupResult: Sendable, Equatable {
    let movedToBin: [URL]
    let skippedChanged: [URL]
    let failures: [String]
}

/// Builds a reviewable keep/remove plan. No item is changed until apply is explicitly called
/// with the set of removal URLs the user approved.
enum DuplicateCleanupService {
    static func makePlan(
        from result: DuplicateScanResult,
        retaining policy: DuplicateRetentionPolicy = .newest
    ) -> DuplicateCleanupPlan {
        let groups = result.groups.compactMap { group -> DuplicateCleanupGroup? in
            guard !group.files.isEmpty else { return nil }
            let ordered = group.files.sorted { lhs, rhs in
                switch policy {
                case .oldest:
                    return (lhs.modified ?? .distantFuture) < (rhs.modified ?? .distantFuture)
                case .newest:
                    return (lhs.modified ?? .distantPast) > (rhs.modified ?? .distantPast)
                case .shortestPath:
                    if lhs.url.path.count != rhs.url.path.count { return lhs.url.path.count < rhs.url.path.count }
                    return lhs.url.path.localizedStandardCompare(rhs.url.path) == .orderedAscending
                }
            }
            guard let keep = ordered.first else { return nil }
            let removals = ordered.dropFirst().compactMap { candidate -> DuplicateCleanupRemoval? in
                guard let identity = FileOperations.identity(of: candidate.url) else { return nil }
                return DuplicateCleanupRemoval(
                    url: candidate.url,
                    expectedIdentity: identity,
                    expectedDigest: group.digest,
                    expectedSize: candidate.size
                )
            }
            return DuplicateCleanupGroup(digest: group.digest, keepURL: keep.url, removals: removals)
        }
        return DuplicateCleanupPlan(groups: groups)
    }

    static func apply(
        _ plan: DuplicateCleanupPlan,
        approvedRemovalURLs: Set<URL>
    ) -> DuplicateCleanupResult {
        var moved: [URL] = []
        var changed: [URL] = []
        var failures: [String] = []
        for item in plan.groups.flatMap(\.removals) where approvedRemovalURLs.contains(item.url) {
            guard FileOperations.identity(of: item.url) == item.expectedIdentity else {
                changed.append(item.url)
                continue
            }
            do {
                var resultingURL: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resultingURL)
                moved.append(item.url)
            } catch {
                failures.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return DuplicateCleanupResult(movedToBin: moved, skippedChanged: changed, failures: failures)
    }
}
