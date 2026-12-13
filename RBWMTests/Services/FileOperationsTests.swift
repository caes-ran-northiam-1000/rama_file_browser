import XCTest
@testable import RBWM

/// Rename, transfer, collisions and reversible filesystem operations (brief §8.6).
final class FileOperationsTests: XCTestCase {

    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-ops-initial", isDirectory: true)
    private let operations = FileOperations()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-ops-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)  // best-effort cleanup of a temp folder
    }

    private func makeFile(_ name: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try "data".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testRenameChangesName() throws {
        let file = try makeFile("old.txt")
        let renamed = try operations.rename(file, to: "new.txt")
        XCTAssertEqual(renamed.lastPathComponent, "new.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testRenameNeverOverwrites() throws {
        let first = try makeFile("a.txt")
        _ = try makeFile("b.txt")
        XCTAssertThrowsError(try operations.rename(first, to: "b.txt")) { error in
            XCTAssertEqual(error as? FileOperationError, .nameInUse("b.txt"))
        }
    }

    func testCopyLeavesOriginalInPlace() throws {
        let source = try makeFile("source.txt")
        let destinationFolder = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

        let result = try operations.transfer(source, into: destinationFolder, copy: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.path))
    }

    func testMoveOnSameVolumeRemovesOriginal() throws {
        let source = try makeFile("move-me.txt")
        let destinationFolder = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

        let result = try operations.transfer(source, into: destinationFolder, copy: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.path))
    }

    func testTransferGivesUniqueNameOnCollision() throws {
        let source = try makeFile("report.pdf")
        let destinationFolder = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        _ = try makeFile("report.pdf", in: destinationFolder)

        let result = try operations.transfer(source, into: destinationFolder, copy: true)
        XCTAssertEqual(result.lastPathComponent, "report copy.pdf")
    }

    func testUniqueNameKeepsExtensionAndCountsCopies() {
        XCTAssertEqual(uniqueName("notes.pdf", existing: []), "notes.pdf")
        XCTAssertEqual(uniqueName("notes.pdf", existing: ["notes.pdf"]), "notes copy.pdf")
        XCTAssertEqual(uniqueName("notes.pdf", existing: ["notes.pdf", "notes copy.pdf"]), "notes copy 2.pdf")
        XCTAssertEqual(uniqueName(".gitignore", existing: [".gitignore"]), ".gitignore copy")
    }

    func testCreateFolderAndDuplicate() throws {
        let folder = try operations.createFolder(named: "New Folder", in: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        let source = try makeFile("source.md")
        let duplicate = try operations.duplicate(source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: duplicate.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testCreateFileAndTextFileUseUniqueNames() throws {
        let file = try operations.createFile(named: "notes.md", in: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: file).count, 0)

        let first = try operations.createTextFileUndoable(in: root).0
        let second = try operations.createTextFileUndoable(in: root).0
        XCTAssertEqual(first.lastPathComponent, "Untitled.txt")
        XCTAssertEqual(second.lastPathComponent, "Untitled copy.txt")
    }

    func testCompressCreatesUniqueArchiveAndKeepsSource() throws {
        let source = try makeFile("report.txt")

        let first = try operations.compress(source)
        let second = try operations.compress(source)

        XCTAssertEqual(first.lastPathComponent, "report.zip")
        XCTAssertEqual(second.lastPathComponent, "report copy.zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))

        let extracted = root.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", first.path, extracted.path]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extracted.appendingPathComponent("report.txt").path))
    }

    func testRenameUndoableRestoresOriginalName() async throws {
        let source = try makeFile("before.txt")
        let (renamed, undo) = try operations.renameUndoable(source, to: "after.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        try await undo.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    }

    func testCopyErrorMessageIsSpecificWhenOriginalKept() {
        let error = FileOperationError.copiedButOriginalKept("report.pdf")
        XCTAssertNotEqual(error, .failed("report.pdf"))
    }

    func testCreateFileNeverOverwritesAnExistingFile() throws {
        let file = try makeFile("protected.txt")
        XCTAssertThrowsError(try operations.createFile(named: "protected.txt", in: root)) { error in
            XCTAssertEqual(error as? FileOperationError, .nameInUse("protected.txt"))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "data")
    }

    func testFolderCannotBeMovedIntoItsOwnSubfolderThroughSymlink() throws {
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("parent-alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: parent)

        XCTAssertThrowsError(try operations.transfer(parent, into: alias.appendingPathComponent("child"), copy: false)) { error in
            XCTAssertEqual(error as? FileOperationError, .invalidTransfer)
        }
    }

    func testFolderCannotBeMovedIntoItsOwnSubfolder() throws {
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)

        XCTAssertThrowsError(try operations.transfer(parent, into: child, copy: false)) { error in
            XCTAssertEqual(error as? FileOperationError, .invalidTransfer)
        }
    }

}
