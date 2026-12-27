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

    func testDurableNativeUndoUsesTheSameExecutorAndPersistsRedoDirection() async throws {
        let manager = UndoManager()
        let original = directory.appendingPathComponent("before.txt")
        try Data("durable payload".utf8).write(to: original)
        let renamed = try FileOperations().rename(original, to: "after.txt")
        let identity = try XCTUnwrap(FileOperations.identity(of: renamed))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: renamed, targetName: "before.txt", expectedIdentity: identity)
        )
        let journalID = UUID()
        let operation = descriptor
            .makeUndoableOperation(label: "Rename")
            .withDurableJournalID(journalID)

        let persisted = await FileUndoCoordinator.shared.registerDurably(operation, with: manager)
        XCTAssertTrue(persisted)
        manager.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
        let afterUndo = try await DurableOperationStore.shared.allUndoEntries()
        XCTAssertEqual(afterUndo.first(where: { $0.id == journalID })?.direction, .redo)
        XCTAssertEqual(afterUndo.first(where: { $0.id == journalID })?.effectiveExecutionState, .ready)

        manager.redo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "durable payload")
        let afterRedo = try await DurableOperationStore.shared.allUndoEntries()
        XCTAssertEqual(afterRedo.first(where: { $0.id == journalID })?.direction, .undo)
        XCTAssertEqual(afterRedo.first(where: { $0.id == journalID })?.effectiveExecutionState, .ready)

        try await DurableOperationStore.shared.removeUndoEntry(journalID)
    }

    func testStaleNativeUndoCannotReplayActionAlreadyAppliedFromRecovery() async throws {
        let manager = UndoManager()
        let original = directory.appendingPathComponent("before.txt")
        try Data("payload".utf8).write(to: original)
        let renamed = try FileOperations().rename(original, to: "after.txt")
        let identity = try XCTUnwrap(FileOperations.identity(of: renamed))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: renamed, targetName: "before.txt", expectedIdentity: identity)
        )
        let journalID = UUID()
        let operation = descriptor
            .makeUndoableOperation(label: "Rename")
            .withDurableJournalID(journalID)

        manager.beginUndoGrouping()
        let persisted = await FileUndoCoordinator.shared.registerDurably(operation, with: manager)
        manager.endUndoGrouping()
        XCTAssertTrue(persisted)

        _ = try await DurableOperationStore.shared.applyPersistentUndo(journalID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))

        // The native manager still holds the pre-recovery descriptor. It must be ignored,
        // not applied a second time and not change the current journal to Needs review.
        manager.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
        let entries = try await DurableOperationStore.shared.allUndoEntries()
        XCTAssertEqual(entries.first(where: { $0.id == journalID })?.direction, .redo)
        XCTAssertEqual(entries.first(where: { $0.id == journalID })?.effectiveExecutionState, .ready)

        try await DurableOperationStore.shared.removeUndoEntry(journalID)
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

    func testGroupedMultiItemMoveSupportsUndoAndRedo() throws {
        let sourceOne = directory.appendingPathComponent("one.txt")
        let sourceTwo = directory.appendingPathComponent("two.txt")
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try Data("one".utf8).write(to: sourceOne)
        try Data("two".utf8).write(to: sourceTwo)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: false)

        let (movedOne, undoOne) = try FileOperations().transferUndoable(sourceOne, into: destinationFolder, copy: false)
        let (movedTwo, undoTwo) = try FileOperations().transferUndoable(sourceTwo, into: destinationFolder, copy: false)
        let batch = UndoableOperation.grouped(label: "Move 2 Items", operations: [undoOne, undoTwo])
        let manager = UndoManager()

        manager.beginUndoGrouping()
        FileUndoCoordinator.shared.register(batch, with: manager)
        manager.endUndoGrouping()

        XCTAssertTrue(FileManager.default.fileExists(atPath: movedOne.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedTwo.path))
        manager.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceOne.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceTwo.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedOne.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedTwo.path))
        XCTAssertTrue(manager.canRedo)

        manager.redo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceOne.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceTwo.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedOne.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedTwo.path))
        XCTAssertTrue(manager.canUndo)
    }

    func testClipboardCopyUndoAndRedoPreservesSource() throws {
        let source = directory.appendingPathComponent("source.txt")
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try Data("copy me".utf8).write(to: source)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: false)

        let (copiedURL, operation) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: true)
        let manager = UndoManager()
        manager.beginUndoGrouping()
        FileUndoCoordinator.shared.register(operation, with: manager)
        manager.endUndoGrouping()

        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedURL.path))
        manager.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copiedURL.path))
        XCTAssertTrue(manager.canRedo)

        manager.redo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copiedURL.path))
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

    func testApplicationUndoManagerIsSharedForAllBrowserWindows() {
        let firstWindowManager = FileUndoCoordinator.shared.applicationUndoManager
        let secondWindowManager = FileUndoCoordinator.shared.applicationUndoManager
        XCTAssertTrue(firstWindowManager === secondWindowManager)
    }

    func testDurableRegistrationPersistsUndoAndRedoBeforeNativeCommandReturns() async throws {
        let original = directory.appendingPathComponent("durable-before.txt")
        try Data("durable".utf8).write(to: original)
        let (renamed, undoOperation) = try FileOperations().renameUndoable(original, to: "durable-after.txt")
        let journalID = UUID()
        let manager = UndoManager()
        let registered = await FileUndoCoordinator.shared.registerDurably(
            undoOperation.withDurableJournalID(journalID),
            with: manager
        )
        XCTAssertTrue(registered)

        let initialEntries = try await DurableOperationStore.shared.allUndoEntries()
        XCTAssertEqual(initialEntries.first(where: { $0.id == journalID })?.direction, .undo)

        manager.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
        let redoEntries = try await DurableOperationStore.shared.allUndoEntries()
        XCTAssertEqual(redoEntries.first(where: { $0.id == journalID })?.direction, .redo)

        manager.redo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        let undoEntries = try await DurableOperationStore.shared.allUndoEntries()
        XCTAssertEqual(undoEntries.first(where: { $0.id == journalID })?.direction, .undo)

        try await DurableOperationStore.shared.removeUndoEntry(journalID)
    }

}
