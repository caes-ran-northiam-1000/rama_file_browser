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
