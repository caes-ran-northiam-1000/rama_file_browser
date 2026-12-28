import XCTest
@testable import RBWM

private final class TestByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0

    func add(_ delta: Int64) {
        lock.lock()
        value += delta
        lock.unlock()
    }

    func currentValue() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

final class FileOperationsTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-ops-initial", isDirectory: true)
    private let operations = FileOperations()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-ops-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func makeFile(_ name: String, in folder: URL? = nil, content: String = "data") throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try content.write(to: url, atomically: true, encoding: .utf8)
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
        XCTAssertThrowsError(try operations.rename(first, to: "b.txt")) {
            XCTAssertEqual($0 as? FileOperationError, .nameInUse("b.txt"))
        }
    }

    func testBatchRenameSupportsSwapsWithoutOverwriting() throws {
        let firstFile = try makeFile("a.txt", content: "A")
        let secondFile = try makeFile("b.txt", content: "B")
        let results = try operations.renameItems([
            FileRenameMove(source: firstFile, destination: root.appendingPathComponent("b.txt")),
            FileRenameMove(source: secondFile, destination: root.appendingPathComponent("a.txt"))
        ])
        XCTAssertEqual(results.map(\.lastPathComponent), ["b.txt", "a.txt"])
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8), "B")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("b.txt"), encoding: .utf8), "A")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasPrefix(".rbwm-rename-") }))
    }

    func testPartialBatchRenameRollbackRestoresSwappedItemsWithoutCollisions() throws {
        let first = try makeFile("a.txt", content: "A")
        let second = try makeFile("b.txt", content: "B")
        let destinationA = root.appendingPathComponent("a.txt")
        let destinationB = root.appendingPathComponent("b.txt")
        let temporaryA = root.appendingPathComponent(".rbwm-rename-test-a.tmp")
        let temporaryB = root.appendingPathComponent(".rbwm-rename-test-b.tmp")
        let moves = [
            FileRenameMove(source: first, destination: destinationB),
            FileRenameMove(source: second, destination: destinationA)
        ]

        // Reproduce a failed finalization after the first half of a swap was published.
        try FileManager.default.moveItem(at: first, to: temporaryA)
        try FileManager.default.moveItem(at: second, to: temporaryB)
        try FileManager.default.moveItem(at: temporaryA, to: destinationB)

        let failures = operations.restoreFinalizedSources(
            moves,
            from: [temporaryA, temporaryB],
            completedCount: 1
        )

        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
        XCTAssertEqual(try String(contentsOf: destinationA, encoding: .utf8), "A")
        XCTAssertEqual(try String(contentsOf: destinationB, encoding: .utf8), "B")
        let remainingNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(remainingNames.contains(where: { $0.hasPrefix(".rbwm-rollback-") }))
        XCTAssertFalse(remainingNames.contains(where: { $0.hasPrefix(".rbwm-rename-test-") }))
    }

    func testBatchRenameRejectsOutsideCollisionWithoutChangingSources() throws {
        let sourceFile = try makeFile("a.txt")
        _ = try makeFile("occupied.txt")
        XCTAssertThrowsError(try operations.renameItems([
            FileRenameMove(source: sourceFile, destination: root.appendingPathComponent("occupied.txt"))
        ]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceFile.path))
    }

    func testBatchRenamePreviewPreservesExtensionsAndDetectsDuplicates() throws {
        let firstDraft = try makeFile("draft-a.txt")
        let secondDraft = try makeFile("draft-b.txt")
        var options = BatchRenameOptions()
        options.findText = "draft-"
        options.replacementText = "report"
        options.prefix = "final-"
        let preview = BatchRenameEngine.preview([firstDraft, secondDraft], options: options)
        XCTAssertEqual(preview.map(\.targetName), ["final-reporta.txt", "final-reportb.txt"])
        XCTAssertTrue(preview.allSatisfy(\.isValid))

        options.replacementText = ""
        options.findText = "draft-a"
        let duplicate = BatchRenameEngine.preview([firstDraft, secondDraft], options: options)
        XCTAssertTrue(duplicate[0].isValid)
    }

    func testBatchRenamePreviewMarksDuplicateTargetsInvalid() throws {
        let first = try makeFile("draft.txt")
        let second = try makeFile("draft-copy.txt")
        var options = BatchRenameOptions()
        options.findText = "-copy"
        options.replacementText = ""
        let preview = BatchRenameEngine.preview([first, second], options: options)
        XCTAssertFalse(preview[0].isValid)
        XCTAssertFalse(preview[1].isValid)
        XCTAssertEqual(preview[0].issue, "More than one item would receive this name.")
        XCTAssertEqual(preview[1].issue, "More than one item would receive this name.")
    }

    func testCopyLeavesOriginalInPlace() throws {
        let source = try makeFile("source.txt")
        let destinationFolder = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let result = try operations.transfer(source, into: destinationFolder, copy: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.path))
    }

    func testCopyConflictNeverRemovesTheExistingDestination() throws {
        let source = try makeFile("source.txt", content: "original source")
        let destination = try makeFile("occupied.txt", content: "user data")

        XCTAssertThrowsError(try FileOperations.copyItemSafely(source, to: destination)) {
            XCTAssertEqual($0 as? FileOperationError, .nameInUse("occupied.txt"))
        }

        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "original source")
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "user data")
        let remainingNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(Set(remainingNames), Set(["source.txt", "occupied.txt"]))
    }

    func testRecognizesItemsAlreadyInTheDestinationFolder() throws {
        let folder = root.appendingPathComponent("same-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let item = try makeFile("already-here.txt", in: folder)
        XCTAssertTrue(FileOperations.isAlreadyInFolder(item, in: folder))
        XCTAssertFalse(FileOperations.isAlreadyInFolder(item, in: root))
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

    func testTransferAvoidsCaseInsensitiveNameCollisions() throws {
        let source = try makeFile("report.pdf")
        let destinationFolder = root.appendingPathComponent("case-insensitive-dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        _ = try makeFile("report.pdf", in: destinationFolder)
        _ = try makeFile("Report copy.pdf", in: destinationFolder)

        let lowerCandidate = destinationFolder.appendingPathComponent("report copy.pdf")
        let caseInsensitiveCollision = FileManager.default.fileExists(atPath: lowerCandidate.path)
        let result = try operations.transfer(source, into: destinationFolder, copy: true)
        XCTAssertEqual(
            result.lastPathComponent,
            caseInsensitiveCollision ? "report copy 2.pdf" : "report copy.pdf"
        )
        XCTAssertEqual(try Data(contentsOf: result), try Data(contentsOf: source))
    }

    func testDuplicateAvoidsCaseInsensitiveCopyNameCollisions() throws {
        let source = try makeFile("report.pdf")
        _ = try makeFile("Report copy.pdf")
        let lowerCandidate = root.appendingPathComponent("report copy.pdf")
        let caseInsensitiveCollision = FileManager.default.fileExists(atPath: lowerCandidate.path)

        let duplicate = try operations.duplicate(source)

        XCTAssertEqual(
            duplicate.lastPathComponent,
            caseInsensitiveCollision ? "report copy 2.pdf" : "report copy.pdf"
        )
        XCTAssertEqual(try Data(contentsOf: duplicate), try Data(contentsOf: source))
    }

    func testTransferSkipsDanglingSymlinkWhenAllocatingDestinationName() throws {
        let source = try makeFile("source.txt")
        let destinationFolder = root.appendingPathComponent("dangling-dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        _ = try makeFile("source.txt", in: destinationFolder)
        let danglingLink = destinationFolder.appendingPathComponent("source copy.txt")
        let missingTarget = destinationFolder.appendingPathComponent("missing-target")
        try FileManager.default.createSymbolicLink(
            atPath: danglingLink.path,
            withDestinationPath: missingTarget.path
        )

        let result = try operations.transfer(source, into: destinationFolder, copy: true)

        XCTAssertEqual(result.lastPathComponent, "source copy 2.txt")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: danglingLink.path),
            missingTarget.path
        )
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
        XCTAssertTrue(FileManager.default.fileExists(atPath: try operations.duplicate(source).path))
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
    }

    func testCompressAvoidsCaseInsensitiveArchiveNameCollisions() throws {
        let source = try makeFile("report.txt")
        _ = try makeFile("Report.zip")
        let lowerCandidate = root.appendingPathComponent("report.zip")
        let caseInsensitiveCollision = FileManager.default.fileExists(atPath: lowerCandidate.path)

        let archive = try operations.compress(source)

        XCTAssertEqual(
            archive.lastPathComponent,
            caseInsensitiveCollision ? "report copy.zip" : "report.zip"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
    }

    func testCreateAndRenameRejectNamesLongerThanFilesystemComponentLimit() throws {
        let tooLong = String(repeating: "a", count: 256)
        let multibyteTooLong = String(repeating: "é", count: 128)
        XCTAssertThrowsError(try operations.createFile(named: tooLong, in: root))
        XCTAssertThrowsError(try operations.createFile(named: multibyteTooLong, in: root))
        let source = try makeFile("short.txt")
        XCTAssertThrowsError(try operations.rename(source, to: tooLong))
        XCTAssertThrowsError(try operations.rename(source, to: multibyteTooLong))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testCompressionRemovesTemporaryStagingArchiveAfterSuccess() throws {
        let source = try makeFile("staged-archive.txt")
        let result = try operations.compress(source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(names.contains(where: { $0.hasPrefix(".rbwm-archive-") }))
    }

    func testUndoRestoreDoesNotOverwriteAnItemCreatedAtOriginalPath() throws {
        let original = try makeFile("restore.txt", content: "original")
        let bin = root.appendingPathComponent("in-bin.txt")
        try FileManager.default.moveItem(at: original, to: bin)
        _ = try makeFile("restore.txt", content: "new")
        XCTAssertThrowsError(try operations.restoreFromBin(bin, to: original)) {
            XCTAssertEqual($0 as? FileOperationError, .undoDestinationOccupied("restore.txt"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: bin.path))
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "new")
    }

    func testRenameUndoableRestoresOriginalName() async throws {
        let source = try makeFile("before.txt")
        let (renamed, undo) = try operations.renameUndoable(source, to: "after.txt")
        let redo = try await undo.undo()
        let undoAgain = try await redo.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        let finalUndo = try await undoAgain.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        _ = finalUndo
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    }

    func testUndoRefusesToRemoveADirectoryWhenANestedFileChanges() async throws {
        let source = root.appendingPathComponent("source-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: source.appendingPathComponent("nested.txt"))

        let (copy, operation) = try operations.duplicateUndoable(source)
        let copiedChild = copy.appendingPathComponent("nested.txt")
        try Data("modified".utf8).write(to: copiedChild)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(120)],
            ofItemAtPath: copiedChild.path
        )

        do {
            _ = try await operation.undo()
            XCTFail("Undo must not remove a directory containing a changed descendant.")
        } catch {
            XCTAssertEqual(
                error as? FileOperationError,
                .failed("source-folder copy changed after it was created, so undo was skipped.")
            )
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try String(contentsOf: copiedChild, encoding: .utf8), "modified")
    }

    func testUndoRefusesToRemoveACreatedFileWhoseModificationDateChanged() async throws {
        let (file, operation) = try operations.createTextFileUndoable(in: root)
        let changedDate = Date().addingTimeInterval(120)
        try FileManager.default.setAttributes([.modificationDate: changedDate], ofItemAtPath: file.path)

        do {
            _ = try await operation.undo()
            XCTFail("Undo must not remove a file whose metadata changed after creation.")
        } catch {
            XCTAssertEqual(
                error as? FileOperationError,
                .failed("Untitled.txt changed after it was created, so undo was skipped.")
            )
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testCreateFileNeverOverwritesAnExistingFile() throws {
        let file = try makeFile("protected.txt")
        XCTAssertThrowsError(try operations.createFile(named: "protected.txt", in: root)) {
            XCTAssertEqual($0 as? FileOperationError, .nameInUse("protected.txt"))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "data")
    }

    func testTransferRejectsMissingSourceBeforePlanningOrExecution() throws {
        let missing = root.appendingPathComponent("vanished.txt")
        XCTAssertThrowsError(try FileOperations.validateTransfer(missing, into: root)) {
            XCTAssertEqual(
                $0 as? FileOperationError,
                .failed("A source item is no longer available.")
            )
        }
    }

    func testTransferValidationAllowsDanglingSymlinkSource() throws {
        let danglingLink = root.appendingPathComponent("dangling-link")
        let missingTarget = root.appendingPathComponent("missing-target")
        try FileManager.default.createSymbolicLink(at: danglingLink, withDestinationURL: missingTarget)

        XCTAssertNoThrow(try FileOperations.validateTransfer(danglingLink, into: root))
    }

    func testFolderCannotBeMovedIntoItsOwnSubfolderThroughSymlink() throws {
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("parent-alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: parent)
        XCTAssertThrowsError(try operations.transfer(parent, into: alias.appendingPathComponent("child"), copy: false)) {
            XCTAssertEqual($0 as? FileOperationError, .invalidTransfer)
        }
    }

    func testFolderCannotBeMovedIntoItsOwnSubfolder() throws {
        let parent = root.appendingPathComponent("parent", isDirectory: true)
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        XCTAssertThrowsError(try operations.transfer(parent, into: child, copy: false)) {
            XCTAssertEqual($0 as? FileOperationError, .invalidTransfer)
        }
    }

    func testCopyReportsCopiedByteCountWithoutChangingSafetyPath() throws {
        let payload = Data(repeating: 0x5A, count: 2 * 1024 * 1024)
        let source = root.appendingPathComponent("large-source.bin")
        try payload.write(to: source)
        let destination = root.appendingPathComponent("large-copy.bin")
        let reported = TestByteCounter()

        try FileOperations.copyItemSafely(source, to: destination) { delta in
            reported.add(delta)
        }

        XCTAssertEqual(reported.currentValue(), Int64(payload.count))
        XCTAssertEqual(try Data(contentsOf: destination), payload)
        XCTAssertEqual(try Data(contentsOf: source), payload)
    }

    func testReplacementPreservesPreviousDestinationAndSupportsUndoRedo() async throws {
        let source = try makeFile("source.txt", content: "new contents")
        let destinationFolder = root.appendingPathComponent("replace-dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let previous = try makeFile("source.txt", in: destinationFolder, content: "previous contents")

        let sourceIdentity = try XCTUnwrap(FileOperations.identity(of: source))
        let destinationIdentity = try XCTUnwrap(FileOperations.identity(of: previous))
        let sourceSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: source))
        let destinationSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: previous))
        let (destination, undo) = try operations.transferReplacingUndoable(
            source,
            into: destinationFolder,
            copy: true,
            preconditions: FileReplacementPreconditions(
                sourceIdentity: sourceIdentity,
                destinationIdentity: destinationIdentity,
                sourceSnapshot: sourceSnapshot,
                destinationSnapshot: destinationSnapshot
            )
        )
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "new contents")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))

        let redo = try await undo.undo()
        XCTAssertEqual(try String(contentsOf: previous, encoding: .utf8), "previous contents")
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "previous contents")

        let nextUndo = try await redo.undo()
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "new contents")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))

        let finalRedo = try await nextUndo.undo()
        XCTAssertEqual(try String(contentsOf: previous, encoding: .utf8), "previous contents")
        XCTAssertNotNil(finalRedo.label)
    }

    func testReplacementRefusesDestinationChangedAfterReview() throws {
        let source = try makeFile("guarded.txt", content: "incoming")
        let destinationFolder = root.appendingPathComponent("guarded-dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let destination = try makeFile("guarded.txt", in: destinationFolder, content: "reviewed version")

        let sourceIdentity = try XCTUnwrap(FileOperations.identity(of: source))
        let destinationIdentity = try XCTUnwrap(FileOperations.identity(of: destination))
        let sourceSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: source))
        let destinationSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: destination))

        try "changed after review".write(to: destination, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(
            try operations.transferReplacingUndoable(
                source,
                into: destinationFolder,
                copy: true,
                preconditions: FileReplacementPreconditions(
                    sourceIdentity: sourceIdentity,
                    destinationIdentity: destinationIdentity,
                    sourceSnapshot: sourceSnapshot,
                    destinationSnapshot: destinationSnapshot
                )
            )
        )
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "changed after review")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "incoming")
    }

}
