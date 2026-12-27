import Darwin
import XCTest
@testable import RBWM

/// Guarantees for no-replace moves, undo identity, and in-place change detection.
final class FileOperationSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-file-safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRenameNeverReplacesAnExistingItem() throws {
        let source = directory.appendingPathComponent("a.txt")
        let existing = directory.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: source)
        try Data("b".utf8).write(to: existing)

        XCTAssertThrowsError(try FileOperations().rename(source, to: "b.txt")) { error in
            XCTAssertEqual(error as? FileOperationError, .nameInUse("b.txt"))
        }
        XCTAssertEqual(try Data(contentsOf: existing), Data("b".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("a".utf8))
    }

    func testMoveWithoutReplacingRefusesAnOccupiedDestination() throws {
        let source = directory.appendingPathComponent("source.txt")
        let target = directory.appendingPathComponent("target.txt")
        try Data("source".utf8).write(to: source)
        try Data("target".utf8).write(to: target)

        XCTAssertThrowsError(try FileOperations.moveWithoutReplacing(source, to: target)) { error in
            XCTAssertEqual(error as? FileOperationError, .nameInUse("target.txt"))
        }
        XCTAssertEqual(try Data(contentsOf: target), Data("target".utf8))
    }

    func testMoveWithoutReplacingMovesIntoAFreeName() throws {
        let source = directory.appendingPathComponent("from.txt")
        let destination = directory.appendingPathComponent("to.txt")
        try Data("payload".utf8).write(to: source)

        try FileOperations.moveWithoutReplacing(source, to: destination)

        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: destination), Data("payload".utf8))
    }

    func testIdentityIsStableForTheSameItemAndNilWhenMissing() throws {
        let file = directory.appendingPathComponent("x.txt")
        try Data("1".utf8).write(to: file)
        let first = FileOperations.identity(of: file)
        XCTAssertNotNil(first)
        XCTAssertEqual(FileOperations.identity(of: file), first)
        XCTAssertNil(FileOperations.identity(of: directory.appendingPathComponent("missing.txt")))
    }

    func testIdentityDetectsSameSizeEditsWhenModificationDateIsRestored() throws {
        let file = directory.appendingPathComponent("same-size.txt")
        try Data("one".utf8).write(to: file)

        var originalMetadata = stat()
        let metadataStatus = file.path.withCString { lstat($0, &originalMetadata) }
        XCTAssertEqual(metadataStatus, 0)
        let originalIdentity = try XCTUnwrap(FileOperations.identity(of: file))
        let originalSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: file))
        usleep(10_000)

        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data("two".utf8))
        try handle.close()

        let originalTimes = [originalMetadata.st_atimespec, originalMetadata.st_mtimespec]
        let timestampStatus = file.path.withCString { path in
            originalTimes.withUnsafeBufferPointer { times in
                utimensat(AT_FDCWD, path, times.baseAddress, 0)
            }
        }
        XCTAssertEqual(timestampStatus, 0)

        let updatedIdentity = try XCTUnwrap(FileOperations.identity(of: file))
        let updatedSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: file))
        XCTAssertEqual(updatedIdentity.modificationNanoseconds, originalIdentity.modificationNanoseconds)
        XCTAssertNotEqual(updatedIdentity.changeNanoseconds, originalIdentity.changeNanoseconds)
        XCTAssertNotEqual(updatedSnapshot, originalSnapshot)
    }

    func testFingerprintChangesWhenAListedFileIsEditedInPlace() async throws {
        let file = directory.appendingPathComponent("notes.txt")
        try Data("one".utf8).write(to: file)
        let before = await DirectoryFingerprint.compute(directory, showHidden: false)
        XCTAssertNotNil(before)

        try Data("one, edited with more bytes".utf8).write(to: file)
        let after = await DirectoryFingerprint.compute(directory, showHidden: false)
        XCTAssertNotEqual(before, after)
    }

    func testFingerprintIsStableWhenNothingChanges() async throws {
        try Data("steady".utf8).write(to: directory.appendingPathComponent("steady.txt"))
        let first = await DirectoryFingerprint.compute(directory, showHidden: false)
        let second = await DirectoryFingerprint.compute(directory, showHidden: false)
        XCTAssertEqual(first, second)
    }
    func testCreateFileUndoCommandSupportsRedoWithoutOverwritingLaterData() async throws {
        let source = directory.appendingPathComponent("notes.txt")
        let (_, undo) = try FileOperations().createFileUndoable(named: "notes.txt", in: directory)

        let redo = try await undo.undo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))

        _ = try FileOperations().createFile(named: "notes.txt", in: directory)
        do {
            _ = try await redo.undo()
            XCTFail("Redo must not overwrite a later file created at the same path.")
        } catch {
            XCTAssertNotNil(error)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testDuplicateUndoCommandCanBeRedoneRepeatedly() async throws {
        let source = directory.appendingPathComponent("original.txt")
        try Data("source".utf8).write(to: source)
        let (duplicate, undo) = try FileOperations().duplicateUndoable(source)

        let redo = try await undo.undo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: duplicate.path))

        let undoAgain = try await redo.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: duplicate.path))

        let redoAgain = try await undoAgain.undo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: duplicate.path))
        _ = redoAgain
    }

    func testSameVolumeMoveUndoRedoUsesOriginalIdentity() async throws {
        let source = directory.appendingPathComponent("move-source.txt")
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        try Data("unchanged".utf8).write(to: source)

        let (destination, undo) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))

        let redo = try await undo.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        let undoAgain = try await redo.undo()
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))

        _ = undoAgain
    }

    func testSameVolumeMoveUndoRefusesToOverwriteANewerSource() async throws {
        let source = directory.appendingPathComponent("move-source.txt")
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: source)

        let (destination, undo) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: false)
        try Data("replacement".utf8).write(to: source)

        do {
            _ = try await undo.undo()
            XCTFail("Undo must refuse to overwrite a replacement at the original path.")
        } catch let error as FileOperationError {
            XCTAssertEqual(error, .undoDestinationOccupied("move-source.txt"))
        }
        XCTAssertEqual(try Data(contentsOf: source), Data("replacement".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

}
