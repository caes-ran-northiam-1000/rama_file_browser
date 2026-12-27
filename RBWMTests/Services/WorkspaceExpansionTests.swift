import XCTest
@testable import RBWM

final class DirectoryPresentationIndexTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-index-initial", isDirectory: true)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testMergeInsertsAndUpdatesStableIdentityWithoutDuplicating() throws {
        let url = root.appendingPathComponent("report.txt")
        try Data("a".utf8).write(to: url)
        let first = try FileItem(url: url)
        var index = DirectoryPresentationIndex()

        let initial = index.merge([first])
        XCTAssertEqual(initial.inserted, [url.standardizedFileURL])
        XCTAssertEqual(index.count, 1)

        try Data("a longer report".utf8).write(to: url)
        let changed = try FileItem(url: url)
        let update = index.merge([changed])

        XCTAssertTrue(update.inserted.isEmpty)
        XCTAssertEqual(update.updated, [url.standardizedFileURL])
        XCTAssertEqual(index.count, 1)
        XCTAssertEqual(index.item(at: url)?.size, 15)
    }

    func testSecondaryExtensionIndexesTrackUpdatedEntries() throws {
        let url = root.appendingPathComponent("draft.txt")
        try Data("draft".utf8).write(to: url)
        var index = DirectoryPresentationIndex()
        index.merge([try FileItem(url: url)])
        XCTAssertEqual(index.items(withExtension: "txt").count, 1)

        let renamedURL = root.appendingPathComponent("draft.md")
        try FileManager.default.moveItem(at: url, to: renamedURL)
        let replacement = try FileItem(url: renamedURL)
        _ = index.replace(with: [replacement])

        XCTAssertTrue(index.items(withExtension: "txt").isEmpty)
        XCTAssertEqual(index.items(withExtension: "md").map(\.name), ["draft.md"])
    }

    func testRepeatedIdentityInOneBatchIsUpsertedOnce() throws {
        let url = root.appendingPathComponent("one.txt")
        try Data("one".utf8).write(to: url)
        let item = try FileItem(url: url)
        var index = DirectoryPresentationIndex()

        let delta = index.merge([item, item])

        XCTAssertEqual(index.count, 1)
        XCTAssertEqual(delta.inserted.count, 1)
        XCTAssertEqual(delta.unchanged.count, 1)
    }
}

@MainActor
final class TabModelDirectoryBatchTests: XCTestCase {
    func testInsertionBatchesAppendAndChangedEntriesUpdateInPlace() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-tab-batches-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let firstURL = root.appendingPathComponent("first.txt")
        let secondURL = root.appendingPathComponent("second.txt")
        try Data("first".utf8).write(to: firstURL)
        try Data("second".utf8).write(to: secondURL)

        let tab = TabModel(location: .folder(root), viewMode: .list)
        let first = try FileItem(url: firstURL)
        tab.appendItems([first])
        XCTAssertEqual(tab.appendedItemRange, 0..<1)

        let second = try FileItem(url: secondURL)
        tab.appendItems([second, first])
        XCTAssertEqual(tab.items.map(\.name), ["first.txt", "second.txt"])
        XCTAssertEqual(tab.appendedItemRange, 1..<2)

        try Data("first file updated".utf8).write(to: firstURL)
        let updatedFirst = try FileItem(url: firstURL)
        tab.appendItems([updatedFirst])

        XCTAssertEqual(tab.items.count, 2)
        XCTAssertEqual(tab.items[0].size, 18)
        XCTAssertEqual(tab.items.map(\.name), ["first.txt", "second.txt"])
        XCTAssertNil(tab.appendedItemRange)
    }
}

final class FolderComparisonServiceTests: XCTestCase {
    private var left = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-compare-left", isDirectory: true)
    private var right = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-compare-right", isDirectory: true)

    override func setUpWithError() throws {
        left = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-compare-left-\(UUID().uuidString)", isDirectory: true)
        right = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-compare-right-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
        try Data("left".utf8).write(to: left.appendingPathComponent("left-only.txt"))
        try Data("right".utf8).write(to: right.appendingPathComponent("right-only.txt"))
        try Data("old".utf8).write(to: left.appendingPathComponent("conflict.txt"))
        try Data("new".utf8).write(to: right.appendingPathComponent("conflict.txt"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: left)
        try? FileManager.default.removeItem(at: right)
    }

    func testTwoWayPlanOnlyCopiesMissingEntriesAndReportsConflicts() async throws {
        let result = try await FolderComparisonService().compare(
            left: left,
            right: right,
            includeContentHashes: true
        )
        let plan = FolderComparisonService.synchronizationPlan(from: result, direction: .twoWay)

        XCTAssertEqual(result.count(for: .leftOnly), 1)
        XCTAssertEqual(result.count(for: .rightOnly), 1)
        XCTAssertEqual(result.count(for: .different), 1)
        XCTAssertEqual(plan.actions.count, 2)
        XCTAssertEqual(plan.conflicts.count, 1)
        XCTAssertTrue(plan.destructiveChanges.isEmpty)
        XCTAssertEqual(Set(plan.actions.map(\.relativePath)), Set(["left-only.txt", "right-only.txt"]))
    }
}

@MainActor
final class OperationByteProgressTests: XCTestCase {
    func testOperationReportsEstimatedBytesForExistingFiles() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-byte-progress-\(UUID().uuidString)")
        let contents = Data(repeating: 0x41, count: 16_384)
        try contents.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let center = FileOperationCenter()
        let result = await center.runBatch(title: "Copy", items: [url]) { _ in }

        XCTAssertEqual(result.bytesTotal, Int64(contents.count))
        XCTAssertEqual(result.bytesProcessed, Int64(contents.count))
        XCTAssertEqual(result.state, .completed)
    }
}

final class SearchRankingAndFacetTests: XCTestCase {
    func testExactNameRanksBeforePrefixAndPartialMatches() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-ranking-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let exactURL = root.appendingPathComponent("report")
        let prefixURL = root.appendingPathComponent("report-2026.txt")
        let partialURL = root.appendingPathComponent("annual-report.txt")
        try Data().write(to: exactURL)
        try Data().write(to: prefixURL)
        try Data().write(to: partialURL)

        let items = try [exactURL, prefixURL, partialURL].map { try FileItem(url: $0) }
        let query = SearchQuery(text: "report", scope: .currentFolder, root: root)
        let ranked = SearchRankingService.rank(items, for: query)

        XCTAssertEqual(ranked.map(\.name), ["report", "report-2026.txt", "annual-report.txt"])
    }

    func testFacetsCountAndApplyAsAndAcrossCategoriesAndOrWithinCategory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-facets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let one = root.appendingPathComponent("one.txt")
        let two = root.appendingPathComponent("two.md")
        try Data("one".utf8).write(to: one)
        try Data("two".utf8).write(to: two)
        let items = try [one, two].map { try FileItem(url: $0) }
        let summary = SearchRankingService.facets(for: items)
        XCTAssertEqual(summary.values(in: "Type").count, 2)

        XCTAssertTrue(SearchRankingService.matchesFacets(
            items[0],
            selected: ["Type": [".txt", ".md"], "Folder": [root.lastPathComponent]]
        ))
        XCTAssertFalse(SearchRankingService.matchesFacets(
            items[0],
            selected: ["Type": [".md"], "Folder": [root.lastPathComponent]]
        ))
    }
}

@MainActor
final class DuplicateCleanupPlanTests: XCTestCase {

    func testFileChangedAfterScanIsSkippedByCleanupPlan() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-stale-duplicate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        try Data("identical content".utf8).write(to: first)
        try Data("identical content".utf8).write(to: second)

        let scan = try await DuplicateFileService().scan(root)
        try Data("different content".utf8).write(to: second)
        let plan = DuplicateCleanupService.makePlan(from: scan, retaining: .shortestPath)
        XCTAssertEqual(plan.removalCount, 1)
        XCTAssertEqual(plan.groups.first?.removals.first?.url, second)

        let outcome = DuplicateCleanupService.apply(plan, approvedRemovalURLs: [second])

        XCTAssertTrue(outcome.movedToBin.isEmpty)
        XCTAssertEqual(outcome.skippedChanged, [second])
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testNoFilesAreChangedUntilRemovalURLsAreApproved() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-duplicate-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        let bytes = Data("identical content".utf8)
        try bytes.write(to: first)
        try bytes.write(to: second)

        let scan = try await DuplicateFileService().scan(root)
        let plan = DuplicateCleanupService.makePlan(from: scan, retaining: .newest)
        XCTAssertEqual(plan.removalCount, 1)
        guard let group = plan.groups.first, let removal = group.removals.first else {
            return XCTFail("Expected one reviewed duplicate removal.")
        }
        XCTAssertNotEqual(group.keepURL, removal.url)

        let unchanged = DuplicateCleanupService.apply(plan, approvedRemovalURLs: [])
        XCTAssertTrue(unchanged.movedToBin.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }
}
