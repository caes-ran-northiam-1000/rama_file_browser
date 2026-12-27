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
        XCTAssertEqual(
            recovered[0].items.first(where: { $0.id == job.items[1].id })?.reviewReason,
            .interrupted
        )
        XCTAssertNotNil(job.items[0].sourceSnapshot)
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

    func testCorruptDurableJournalIsPreservedInsteadOfReset() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = directory.appendingPathComponent("durable-operation-journal.json")
        let originalData = Data("{ invalid journal".utf8)
        try originalData.write(to: journal)

        let store = DurableOperationStore(store: PersistenceStore(directory: directory))
        do {
            _ = try await store.recoverableCopyJobs()
            XCTFail("A corrupt operation journal must not be treated as empty.")
        } catch {
            XCTAssertEqual(try Data(contentsOf: journal), originalData)
        }
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("durable-operation-journal.json.") && $0.pathExtension == "bak" }
        XCTAssertEqual(backups.count, 1)
    }

    func testLaunchReconciliationDoesNotInterruptWorkInAnotherWindow() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = try write("after.txt", in: directory, contents: "data")
        let identity = try XCTUnwrap(FileOperations.identity(of: item))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: item, targetName: "before.txt", expectedIdentity: identity)
        )
        let store = DurableOperationStore(store: PersistenceStore(directory: directory))
        let id = UUID()
        try await store.upsertUndoEntry(id: id, label: "Rename", descriptor: descriptor, direction: .undo)
        try await store.markInterruptedJobs()
        _ = try await store.beginUndoExecution(id)

        // A second browser window shares this store during the same launch.
        try await store.markInterruptedJobs()
        let entries = try await store.allUndoEntries()
        XCTAssertEqual(entries.first?.effectiveExecutionState, .applying)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
    }

    func testPerItemReviewReasonPersistsAcrossStoreReconstruction() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try write("source.txt", in: directory, contents: "payload")
        let destination = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let first = DurableOperationStore(store: PersistenceStore(directory: directory))
        let job = try await first.createCopyJob(items: [(source: source, destinationFolder: destination)])
        try await first.markItemNeedsReview(
            jobID: job.id,
            itemID: job.items[0].id,
            reason: .destinationChanged
        )

        let reopened = DurableOperationStore(store: PersistenceStore(directory: directory))
        let recovered = try await reopened.recoverableCopyJobs()
        XCTAssertEqual(recovered.first?.items.first?.reviewReason, .destinationChanged)
        XCTAssertEqual(recovered.first?.items.first?.displayName, "source.txt")
    }

    func testUndoJournalRetentionNeverDropsNeedsReviewEntries() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = try write("retention.txt", in: directory, contents: "payload")
        let identity = try XCTUnwrap(FileOperations.identity(of: item))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: item, targetName: "retention-renamed.txt", expectedIdentity: identity)
        )
        let store = DurableOperationStore(store: PersistenceStore(directory: directory))
        let reviewID = UUID()
        try await store.upsertUndoEntry(id: reviewID, label: "Review", descriptor: descriptor, direction: .undo)
        _ = try await store.beginUndoExecution(reviewID)
        try await store.markUndoNeedsReview(reviewID)

        for index in 0..<DurableOperationStore.maximumUndoEntries {
            try await store.upsertUndoEntry(
                id: UUID(),
                label: "Undo \(index)",
                descriptor: descriptor,
                direction: .undo
            )
        }

        let entries = try await store.allUndoEntries()
        XCTAssertEqual(entries.count, DurableOperationStore.maximumUndoEntries)
        XCTAssertEqual(entries.first(where: { $0.id == reviewID })?.effectiveExecutionState, .needsReview)
    }

    func testFailedJournalSaveRollsBackInMemoryMutation() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let blockedDirectory = directory.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blockedDirectory)
        let item = try write("item.txt", in: directory, contents: "payload")
        let identity = try XCTUnwrap(FileOperations.identity(of: item))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: item, targetName: "renamed.txt", expectedIdentity: identity)
        )
        let store = DurableOperationStore(store: PersistenceStore(directory: blockedDirectory))

        do {
            try await store.upsertUndoEntry(
                id: UUID(),
                label: "Rename",
                descriptor: descriptor,
                direction: .undo
            )
            XCTFail("The intentionally blocked persistence directory must reject the journal write.")
        } catch {
            // Expected: neither the durable file nor the actor's in-memory snapshot is committed.
        }
        let remainingEntries = try await store.allUndoEntries()
        XCTAssertTrue(remainingEntries.isEmpty)
    }

    func testActiveCopyJobsAreNotEvictedAtHistoryLimit() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try write("source.txt", in: directory, contents: "payload")
        let destination = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let store = DurableOperationStore(store: PersistenceStore(directory: directory))

        for _ in 0..<(DurableOperationStore.maximumCopyJobs + 1) {
            _ = try await store.createCopyJob(items: [(source: source, destinationFolder: destination)])
        }
        let jobs = try await store.recoverableCopyJobs()
        XCTAssertEqual(jobs.count, DurableOperationStore.maximumCopyJobs + 1)
        XCTAssertTrue(jobs.allSatisfy { $0.pendingCount == 1 })
    }

    func testUndoIntentIsMarkedForReviewAfterSimulatedRelaunch() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let renamed = try write("after.txt", in: directory, contents: "data")
        let identity = try XCTUnwrap(FileOperations.identity(of: renamed))
        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.rename(item: renamed, targetName: "before.txt", expectedIdentity: identity)
        )
        let id = UUID()
        let firstStore = DurableOperationStore(store: PersistenceStore(directory: directory))
        try await firstStore.upsertUndoEntry(
            id: id,
            label: "Rename",
            descriptor: descriptor,
            direction: .undo
        )

        let applyingResult = try await firstStore.beginUndoExecution(id)
        let applying = try XCTUnwrap(applyingResult)
        XCTAssertEqual(applying.effectiveExecutionState, .applying)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))

        let nextLaunch = DurableOperationStore(store: PersistenceStore(directory: directory))
        try await nextLaunch.markInterruptedJobs()
        let recoveredEntries = try await nextLaunch.allUndoEntries()
        let recovered = try XCTUnwrap(recoveredEntries.first)
        XCTAssertEqual(recovered.effectiveExecutionState, .needsReview)
        do {
            _ = try await nextLaunch.beginUndoExecution(id)
            XCTFail("An interrupted undo must never be applied again automatically.")
        } catch {
            XCTAssertEqual(error as? DurableOperationError, .undoNeedsReview)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
    }

    func testSourceSnapshotDetectsNestedEditsWhileContainerIdentityRemainsStable() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let child = try write("nested.txt", in: source, contents: "before")
        let containerIdentity = PersistedFileIdentity(try XCTUnwrap(FileOperations.identity(of: source)))
        let snapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: source))

        try "after".write(to: child, atomically: true, encoding: .utf8)

        XCTAssertFalse(PersistedFileOperationSnapshot(snapshot).matches(source))
        XCTAssertTrue(containerIdentity.matchesStableContainer(source))
    }

    func testGroupedReplacementUndoAndRedoRestoresBothItemsInSafeOrder() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try write("target.txt", in: directory, contents: "original")
        let originalBin = try XCTUnwrap(FileOperations().trash(original))
        let replacement = try write("target.txt", in: directory, contents: "replacement")
        let source = try write("source.txt", in: directory, contents: "replacement")
        let replacementSnapshot = try XCTUnwrap(FileOperations.operationSnapshot(of: replacement))
        let replacementUndo = try XCTUnwrap(
            DurableUndoDescriptor.copyCreated(
                output: replacement,
                source: source,
                destinationFolder: directory,
                snapshot: replacementSnapshot
            )
        )
        let restoreOriginal = try XCTUnwrap(
            DurableUndoDescriptor.restoreBinnedItem(binItemURL: originalBin, to: original)
        )
        let replacementDescriptor = DurableUndoDescriptor.grouped([replacementUndo, restoreOriginal])

        let redo = try DurableUndoExecutor.apply(replacementDescriptor)
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "original")
        XCTAssertFalse(FileManager.default.fileExists(atPath: replacement.path))

        _ = try DurableUndoExecutor.apply(redo)
        XCTAssertEqual(try String(contentsOf: replacement, encoding: .utf8), "replacement")
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
    }

    func testCreatedFileDescriptorSupportsRestartSafeUndoAndRedo() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (created, operation) = try FileOperations().createFileUndoable(named: "created.txt", in: directory)
        let descriptor = try XCTUnwrap(operation.durableDescriptor)

        let redo = try DurableUndoExecutor.apply(descriptor)
        XCTAssertFalse(FileManager.default.fileExists(atPath: created.path))

        _ = try DurableUndoExecutor.apply(redo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: created.path))
    }

    func testCrossVolumeMoveDescriptorRestoresBothSidesAndSupportsRedo() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let original = try write("item.txt", in: sourceFolder, contents: "original payload")
        let originalBin = try XCTUnwrap(FileOperations().trash(original))
        let destination = try write("item.txt", in: destinationFolder, contents: "original payload")

        let descriptor = try XCTUnwrap(
            DurableUndoDescriptor.crossVolumeMove(
                originalURL: original,
                originalBinURL: originalBin,
                destinationURL: destination,
                destinationFolder: destinationFolder
            )
        )
        let redo = try DurableUndoExecutor.apply(descriptor)
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "original payload")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        _ = try DurableUndoExecutor.apply(redo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "original payload")
    }

    func testNativeCrossVolumeUndoReturnsDurableRedoDescriptor() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let original = try write("item.txt", in: sourceFolder, contents: "payload")
        let originalBin = try XCTUnwrap(FileOperations().trash(original))
        let destination = try write("item.txt", in: destinationFolder, contents: "payload")
        let copyIdentity = try XCTUnwrap(FileOperations.identity(of: destination))
        let operation = FileOperations().crossVolumeMoveUndoCommand(
            originalURL: original,
            destinationURL: destination,
            originalBinURL: originalBin,
            copyIdentity: copyIdentity,
            destinationFolder: destinationFolder
        )

        let redo = try await operation.undo()
        XCTAssertNotNil(redo.durableDescriptor)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        let undoAgain = try await redo.undo()
        XCTAssertNotNil(undoAgain.durableDescriptor)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "payload")
    }

    func testDurableMoveRejectsItemMovedToAnotherParent() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        let thirdFolder = directory.appendingPathComponent("third", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thirdFolder, withIntermediateDirectories: true)
        let source = try write("item.txt", in: sourceFolder, contents: "payload")
        let (moved, operation) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: false)
        let descriptor = try XCTUnwrap(operation.durableDescriptor)
        let relocated = thirdFolder.appendingPathComponent(moved.lastPathComponent)
        try FileManager.default.moveItem(at: moved, to: relocated)

        XCTAssertThrowsError(try DurableUndoExecutor.apply(descriptor))
        XCTAssertTrue(FileManager.default.fileExists(atPath: relocated.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testDurableCopyUndoRejectsOutputMovedOutOfDestinationFolder() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFolder = directory.appendingPathComponent("source", isDirectory: true)
        let destinationFolder = directory.appendingPathComponent("destination", isDirectory: true)
        let thirdFolder = directory.appendingPathComponent("third", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thirdFolder, withIntermediateDirectories: true)
        let source = try write("source.txt", in: sourceFolder, contents: "payload")
        let (output, operation) = try FileOperations().transferUndoable(source, into: destinationFolder, copy: true)
        let descriptor = try XCTUnwrap(operation.durableDescriptor)
        let relocated = thirdFolder.appendingPathComponent(output.lastPathComponent)
        try FileManager.default.moveItem(at: output, to: relocated)

        XCTAssertThrowsError(try DurableUndoExecutor.apply(descriptor))
        XCTAssertTrue(FileManager.default.fileExists(atPath: relocated.path))
    }

    func testTrashDescriptorSupportsRestartSafeUndoAndRedo() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try write("binned.txt", in: directory, contents: "payload")
        let operation = try XCTUnwrap(FileOperations().trashUndoable(file))
        let descriptor = try XCTUnwrap(operation.durableDescriptor)

        let redo = try DurableUndoExecutor.apply(descriptor)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "payload")

        _ = try DurableUndoExecutor.apply(redo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }


}
