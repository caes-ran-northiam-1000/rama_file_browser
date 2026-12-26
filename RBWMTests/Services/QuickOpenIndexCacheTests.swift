import Foundation
import XCTest
@testable import RBWM

final class QuickOpenIndexCacheTests: XCTestCase {
    func testBoundedCacheEvictsLeastRecentlyUsedRepository() async {
        let cache = QuickOpenIndexCache()
        let fingerprint = QuickOpenIndexCacheFingerprint(
            exists: true,
            modifiedAt: Date(timeIntervalSince1970: 1_700_000_000),
            size: 128,
            fileNumber: 42
        )

        for index in 0..<QuickOpenIndexCache.maximumCachedRepositories {
            await cache.store(["tracked-\(index).swift"], for: "repo-\(index)", fingerprint: fingerprint)
        }

        let recentlyUsed = await cache.paths(for: "repo-0", fingerprint: fingerprint)
        XCTAssertEqual(recentlyUsed, ["tracked-0.swift"])

        await cache.store(["new.swift"], for: "repo-new", fingerprint: fingerprint)

        let retained = await cache.paths(for: "repo-0", fingerprint: fingerprint)
        let evicted = await cache.paths(for: "repo-1", fingerprint: fingerprint)
        let metrics = await cache.metrics()

        XCTAssertEqual(retained, ["tracked-0.swift"])
        XCTAssertNil(evicted)
        XCTAssertEqual(metrics.cachedRepositories, QuickOpenIndexCache.maximumCachedRepositories)
    }

    func testInvalidateRemovesOneRepositoryOrAllRepositories() async {
        let cache = QuickOpenIndexCache()
        let fingerprint = QuickOpenIndexCacheFingerprint(
            exists: false,
            modifiedAt: nil,
            size: 0,
            fileNumber: 0
        )
        await cache.store(["a.swift"], for: "repo-a", fingerprint: fingerprint)
        await cache.store(["b.swift"], for: "repo-b", fingerprint: fingerprint)

        await cache.invalidate(repositoryPath: "repo-a")
        let missing = await cache.paths(for: "repo-a", fingerprint: fingerprint)
        let retained = await cache.paths(for: "repo-b", fingerprint: fingerprint)
        XCTAssertNil(missing)
        XCTAssertEqual(retained, ["b.swift"])

        await cache.invalidate()
        let metrics = await cache.metrics()
        XCTAssertEqual(metrics.cachedRepositories, 0)
    }
}
