import AppKit
import XCTest
@testable import RBWM

@MainActor
final class FileUndoCoordinatorTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-undo-coordinator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testNativeUndoAndRedoRegisterOppositeActionBeforeReturning() throws {
        let manager = UndoManager()
        let file = directory.appendingPathComponent("created.txt")
        let (_, operation) = try FileOperations().createFileUndoable(named: "created.txt", in: directory)

        manager.beginUndoGrouping()
        FileUndoCoordinator.shared.register(operation, with: manager)
        manager.endUndoGrouping()

        XCTAssertTrue(manager.canUndo)
        manager.undo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(manager.canRedo)

        manager.redo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(manager.canUndo)
    }

    func testChangedCreatedItemMakesUndoFailWithoutRemovingReplacement() throws {
        let manager = UndoManager()
        let file = directory.appendingPathComponent("created.txt")
        let (_, operation) = try FileOperations().createFileUndoable(named: "created.txt", in: directory)

        try FileManager.default.removeItem(at: file)
        try Data("replacement".utf8).write(to: file)

        manager.beginUndoGrouping()
        FileUndoCoordinator.shared.register(operation, with: manager)
        manager.endUndoGrouping()
        manager.undo()

        XCTAssertEqual(try Data(contentsOf: file), Data("replacement".utf8))
        XCTAssertNotNil(FileUndoCoordinator.shared.lastError)
        XCTAssertTrue(manager.canUndo, "A failed undo should retain a retry path.")
    }
}
