import XCTest
@testable import RBWM

final class FileConflictPlannerTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-conflict-plan-initial", isDirectory: true)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-conflict-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, in folder: URL, contents: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testPlanCapturesFilesystemSnapshotsAndRejectsChangedDestination() throws {
        let sourceFolder = root.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        _ = try write("report.txt", in: sourceFolder, contents: "incoming")
        let destination = try write("report.txt", in: destinationFolder, contents: "existing")

        let plan = try FileConflictPlanner.plan(
            sources: [sourceFolder.appendingPathComponent("report.txt")],
            into: destinationFolder
        )

        XCTAssertEqual(plan.decisions.count, 1)
        XCTAssertTrue(FileConflictPlanner.isCurrent(plan))

        _ = try write("report.txt", in: destinationFolder, contents: "changed after review")
        XCTAssertFalse(FileConflictPlanner.isCurrent(plan))
        XCTAssertEqual(destination.lastPathComponent, "report.txt")
    }

    func testOnlyOrdinaryDirectoriesAreMergeable() throws {
        let folder = root.appendingPathComponent("ordinary", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try write("item.txt", in: root, contents: "content")

        XCTAssertTrue(FileConflictPlanner.isMergeableDirectory(folder))
        XCTAssertFalse(FileConflictPlanner.isMergeableDirectory(file))
    }

    func testPlanRejectsMovingSelectedFolderIntoItsDescendantBeforeExecution() throws {
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)

        XCTAssertThrowsError(try FileConflictPlanner.plan(sources: [parent], into: child)) {
            XCTAssertEqual($0 as? FileOperationError, .invalidTransfer)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: parent.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: child.path))
    }

    func testPlanRejectsUnavailableSourceBeforePlanningTheBatch() throws {
        let sourceFolder = root.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let available = try write("available.txt", in: sourceFolder, contents: "payload")
        let missing = sourceFolder.appendingPathComponent("missing.txt")

        XCTAssertThrowsError(
            try FileConflictPlanner.plan(sources: [available, missing], into: destinationFolder)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationFolder.appendingPathComponent("available.txt").path))
    }

    func testPlanDetectsNestedFileChangesInDirectoryConflicts() throws {
        let sourceFolder = root.appendingPathComponent("source-folder", isDirectory: true)
        let destinationFolder = root.appendingPathComponent("destination-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let source = sourceFolder.appendingPathComponent("Bundle", isDirectory: true)
        let destination = destinationFolder.appendingPathComponent("Bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        _ = try write("child.txt", in: source, contents: "incoming")
        let existingChild = try write("child.txt", in: destination, contents: "existing")

        let plan = try FileConflictPlanner.plan(sources: [source], into: destinationFolder)
        XCTAssertTrue(FileConflictPlanner.isCurrent(plan))

        try "nested edit".write(to: existingChild, atomically: true, encoding: .utf8)
        XCTAssertFalse(FileConflictPlanner.isCurrent(plan))
    }

}
