import XCTest
@testable import RBWM

final class DurableOperationStoreTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-durable-operations-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ name: String, in folder: URL, contents: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testBookmarkRoundTripResolvesSameFilesystemIdentity() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try write("bookmark.txt", in: directory, contents: "bookmark content")

        let identity = try XCTUnwrap(FileOperations.identity(of: file))
        let bookmark = try FileAccessBookmark.capture(file)
        let resolved = try bookmark.resolve()

        XCTAssertEqual(resolved.url.standardizedFileURL, file.standardizedFileURL)
        XCTAssertTrue(PersistedFileIdentity(identity).matches(resolved.url))
    }

    func testInterruptedCopyKeepsPendingItemsResumableAndMarksInFlightForReview() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sources = directory.appendingPathComponent("sources", isDirectory: true)
        let destination = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let first = try write("first.txt", in: sources, contents: "first")
        let second = try write("second.txt", in: sources, contents: "second")

        let firstStore = DurableOperationStore(store: PersistenceStore(directory: directory))
        let job = try await firstStore.createCopyJob(items: [
            (source: first, destinationFolder: destination),
            (source: second, destinationFolder: destination)
        ])
        try await firstStore.markItemInProgress(jobID: job.id, itemID: job.items[1].id)

        let nextLaunch = DurableOperationStore(store: PersistenceStore(directory: directory))
        try await nextLaunch.markInterruptedJobs()
        let recovered = try await nextLaunch.recoverableCopyJobs()

        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(recovered[0].pendingCount, 1)
        XCTAssertEqual(recovered[0].needsReviewCount, 1)
        XCTAssertEqual(recovered[0].items.first(where: { $0.id == job.items[0].id })?.state, .pending)
        XCTAssertEqual(recovered[0].items.first(where: { $0.id == job.items[1].id })?.state, .needsReview)
    }

    func testDurableRenameDescriptorSupportsUndoAndRedo() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try write("before.txt", in: directory, contents: "same data")
        let renamed = try FileOperations().rename(original, to: "after.txt")
        let identity = try XCTUnwrap(FileOperations.identity(of: renamed))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: renamed, targetName: "before.txt", expectedIdentity: identity)
        )

        let redo = try DurableUndoExecutor.apply(descriptor)
        let restored = directory.appendingPathComponent("before.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: restored.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))

        _ = try DurableUndoExecutor.apply(redo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: restored.path))
    }

    func testDurableMoveDescriptorRefusesOccupiedDestination() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let moved = try write("item.txt", in: destinationFolder, contents: "moved")
        let original = sourceFolder.appendingPathComponent("item.txt")
        let identity = try XCTUnwrap(FileOperations.identity(of: moved))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.move(item: moved, to: original, expectedIdentity: identity)
        )
        _ = try write("item.txt", in: sourceFolder, contents: "competing file")

        XCTAssertThrowsError(try DurableUndoExecutor.apply(descriptor))
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "moved")
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "competing file")
    }

    func testDurableCopyDescriptorSupportsUndoAndRedoWithSourceRevalidation() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let source = try write("source.txt", in: sourceFolder, contents: "copy payload")

        let (output, operation) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: true)
        let descriptor = try XCTUnwrap(operation.durableDescriptor)
        let redo = try DurableUndoExecutor.apply(descriptor)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))

        let nextUndo = try DurableUndoExecutor.apply(redo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "copy payload")

        try "changed source".write(to: source, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try DurableUndoExecutor.apply(nextUndo))
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    func testDurableUndoJournalSurvivesStoreReconstruction() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try write("renamed.txt", in: directory, contents: "data")
        let identity = try XCTUnwrap(FileOperations.identity(of: source))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: source, targetName: "original.txt", expectedIdentity: identity)
        )
        let first = DurableOperationStore(store: PersistenceStore(directory: directory))
        let id = UUID()
        try await first.upsertUndoEntry(
            id: id,
            label: "Rename",
            descriptor: descriptor,
            direction: .undo
        )

        let second = DurableOperationStore(store: PersistenceStore(directory: directory))
        let entries = try await second.allUndoEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.id, id)
        XCTAssertEqual(entries.first?.descriptor, descriptor)
        XCTAssertEqual(entries.first?.direction, .undo)
    }
 
    func testDurableMoveDescriptorSupportsUndoAndRedo() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let source = try write("move.txt", in: sourceFolder, contents: "move payload")

        let (moved, operation) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: false)
        let descriptor = try XCTUnwrap(operation.durableDescriptor)
        let redo = try DurableUndoExecutor.apply(descriptor)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))

        _ = try DurableUndoExecutor.apply(redo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "move payload")
    }

    func testPersistentUndoReturnsAndStoresTheRedoDirection() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try write("before.txt", in: directory, contents: "data")
        let renamed = try FileOperations().rename(original, to: "after.txt")
        let identity = try XCTUnwrap(FileOperations.identity(of: renamed))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: renamed, targetName: "before.txt", expectedIdentity: identity)
        )
        let id = UUID()
        let store = DurableOperationStore(store: PersistenceStore(directory: directory))
        try await store.upsertUndoEntry(id: id, label: "Rename", descriptor: descriptor, direction: .undo)

        let updatedResult = try await store.applyPersistentUndo(id)
        let updated = try XCTUnwrap(updatedResult)
        XCTAssertEqual(updated.direction, .redo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))

        let reopened = DurableOperationStore(store: PersistenceStore(directory: directory))
        let entries = try await reopened.allUndoEntries()
        XCTAssertEqual(entries.first?.id, id)
        XCTAssertEqual(entries.first?.direction, .redo)

        _ = try await reopened.applyPersistentUndo(id)
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "data")
    }

}
