import XCTest
@testable import RBWM

/// Comment file round trips, cross-instance concurrency, corruption, version checks, ownership and migration.
final class CommentsStoreTests: XCTestCase {
    private var folder: URL!
    private var storeRoot: URL!
    private var store: CommentsStore!

    private static var fixturesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    override func setUpWithError() throws {
        let id = UUID().uuidString
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-comments-\(id)", isDirectory: true)
        storeRoot = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-comments-store-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = CommentsStore(storeDirectory: storeRoot)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: storeRoot)
    }

    private func makeComment(_ text: String, authorId: String = "tester") -> Comment {
        Comment(id: UUID(), authorId: authorId, authorName: "Tester",
                createdAt: Date(), editedAt: nil, text: text, replies: [])
    }

    func testMissingFileLoadsAsEmpty() async throws {
        let file = try await store.load(in: folder)
        XCTAssertTrue(file.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL(in: folder).path))
    }

    func testCommentsAreStoredOutsideTheBrowsedFolder() async throws {
        try await store.addComment(makeComment("Hello"), toItemNamed: "README.md", in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(CommentsStore.fileName).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(in: folder).path))
        XCTAssertFalse(store.fileURL(in: folder).path.hasPrefix(folder.path))
    }

    func testCommentRoundTrip() async throws {
        try await store.addComment(makeComment("Hello"), toItemNamed: "README.md", in: folder)
        let saved = try await store.load(in: folder)
        XCTAssertEqual(saved.items["README.md"]?.first?.text, "Hello")
    }

    func testReplyAttachesToThreadRoot() async throws {
        let root = makeComment("Root")
        try await store.addComment(root, toItemNamed: "README.md", in: folder)
        try await store.addReply(makeComment("Reply"), toThread: root.id, itemNamed: "README.md", in: folder)
        let saved = try await store.load(in: folder)
        let thread = try XCTUnwrap(saved.items["README.md"]?.first)
        XCTAssertEqual(thread.replies.map(\.text), ["Reply"])
    }

    func testConcurrentInstancesDoNotLoseCommentUpdates() async throws {
        let count = 32
        guard let targetFolder = folder else {
            XCTFail("folder should not be nil")
            return
        }
        guard let root = storeRoot else {
            XCTFail("storeRoot should not be nil")
            return
        }
        let comments = (0..<count).map { makeComment("comment \($0)") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for comment in comments {
                group.addTask {
                    try await CommentsStore(storeDirectory: root).addComment(
                        comment,
                        toItemNamed: "README.md",
                        in: targetFolder
                    )
                }
            }
            try await group.waitForAll()
        }
        let saved = try await store.load(in: folder)
        XCTAssertEqual(saved.items["README.md"]?.count, count)
    }

    func testRenameItemsSupportsSwapsWithoutLosingComments() async throws {
        try await store.addComment(makeComment("A"), toItemNamed: "a.txt", in: folder)
        try await store.addComment(makeComment("B"), toItemNamed: "b.txt", in: folder)
        try await store.renameItems(["a.txt": "b.txt", "b.txt": "a.txt"], in: folder)
        let saved = try await store.load(in: folder)
        XCTAssertEqual(saved.items["a.txt"]?.map(\.text), ["B"])
        XCTAssertEqual(saved.items["b.txt"]?.map(\.text), ["A"])
    }

    func testRenameDoesNotCreateCommentsFileWhenFolderHasNoComments() async throws {
        try await store.renameItem(from: "before.txt", to: "after.txt", in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL(in: folder).path))
    }

    func testReplyCanBeEditedAndDeletedByItsAuthor() async throws {
        let root = makeComment("Root")
        let reply = makeComment("Original reply", authorId: CommentIdentity.currentID)
        try await store.addComment(root, toItemNamed: "thread.txt", in: folder)
        try await store.addReply(reply, toThread: root.id, itemNamed: "thread.txt", in: folder)
        try await store.editComment(reply.id, itemNamed: "thread.txt", text: "Edited reply", in: folder)
        let edited = try await store.load(in: folder)
        XCTAssertEqual(edited.items["thread.txt"]?.first?.replies.first?.text, "Edited reply")
        try await store.deleteComment(reply.id, itemNamed: "thread.txt", in: folder)
        let deleted = try await store.load(in: folder)
        XCTAssertTrue(deleted.items["thread.txt"]?.first?.replies.isEmpty ?? false)
    }

    func testReplyCannotBeEditedOrDeletedByAnotherAuthor() async throws {
        let root = makeComment("Root")
        let reply = makeComment("Their reply", authorId: "somebody-else")
        try await store.addComment(root, toItemNamed: "thread.txt", in: folder)
        try await store.addReply(reply, toThread: root.id, itemNamed: "thread.txt", in: folder)
        do {
            try await store.editComment(reply.id, itemNamed: "thread.txt", text: "Changed", in: folder)
            XCTFail("An author must not edit another person's reply")
        } catch { XCTAssertEqual(error as? CommentsError, .notAuthor) }
        do {
            try await store.deleteComment(reply.id, itemNamed: "thread.txt", in: folder)
            XCTFail("An author must not delete another person's reply")
        } catch { XCTAssertEqual(error as? CommentsError, .notAuthor) }
    }

    func testLoginNameDoesNotGrantOwnership() async throws {
        // A comment claiming the login name as its author must not be editable: ownership is the install ID.
        let root = makeComment("Root")
        let spoofed = makeComment("Spoofed", authorId: NSUserName())
        try await store.addComment(root, toItemNamed: "thread.txt", in: folder)
        try await store.addReply(spoofed, toThread: root.id, itemNamed: "thread.txt", in: folder)
        do {
            try await store.deleteComment(spoofed.id, itemNamed: "thread.txt", in: folder)
            XCTFail("A login name must not confer ownership")
        } catch { XCTAssertEqual(error as? CommentsError, .notAuthor) }
    }

    func testCorruptFileThrowsAndIsNotOverwritten() async throws {
        let corrupt = try Data(contentsOf: Self.fixturesURL.appendingPathComponent("rbwm-comments_corrupt.json"))
        let target = store.fileURL(in: folder)
        try FileManager.default.createDirectory(at: storeRoot, withIntermediateDirectories: true)
        try corrupt.write(to: target)
        do {
            _ = try await store.load(in: folder)
            XCTFail("Expected unreadable error")
        } catch { XCTAssertEqual(error as? CommentsError, .unreadable(target)) }
        XCTAssertEqual(try Data(contentsOf: target), corrupt)
    }

    func testUnknownVersionIsRejected() async throws {
        try FileManager.default.createDirectory(at: storeRoot, withIntermediateDirectories: true)
        try Data(#"{ "version": 2, "items": {} }"#.utf8).write(to: store.fileURL(in: folder))
        do {
            _ = try await store.load(in: folder)
            XCTFail("Expected version rejection")
        } catch { XCTAssertNotNil(error as? CommentsError) }
    }

    func testLegacyInFolderFileIsReadAndMigratedOnNextWriteWithoutBeingDeleted() async throws {
        let legacy = folder.appendingPathComponent(CommentsStore.fileName)
        try FileManager.default.copyItem(
            at: Self.fixturesURL.appendingPathComponent("rbwm-comments_v1.json"),
            to: legacy
        )
        let loaded = try await store.load(in: folder)
        XCTAssertEqual(loaded.items["README.md"]?.first?.authorId, "john_doe")

        try await store.addComment(makeComment("New"), toItemNamed: "new.txt", in: folder)
        let migrated = try await store.load(in: folder)
        XCTAssertNotNil(migrated.items["README.md"])
        XCTAssertNotNil(migrated.items["new.txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path), "Legacy files are never deleted.")
    }

    func testMissingReplyTargetIsReported() async throws {
        do {
            try await store.addReply(makeComment("Reply"), toThread: UUID(), itemNamed: "missing.txt", in: folder)
            XCTFail("A missing thread must fail")
        } catch { XCTAssertEqual(error as? CommentsError, .targetNotFound) }
    }

    func testMissingEditAndDeleteTargetsAreReported() async throws {
        do {
            try await store.editComment(UUID(), itemNamed: "missing.txt", text: "Changed", in: folder)
            XCTFail("A missing comment must fail")
        } catch { XCTAssertEqual(error as? CommentsError, .targetNotFound) }
        do {
            try await store.deleteComment(UUID(), itemNamed: "missing.txt", in: folder)
            XCTFail("A missing comment must fail")
        } catch { XCTAssertEqual(error as? CommentsError, .targetNotFound) }
    }

    func testValidFixtureLoadsFromLegacyLocation() async throws {
        try FileManager.default.copyItem(
            at: Self.fixturesURL.appendingPathComponent("rbwm-comments_v1.json"),
            to: folder.appendingPathComponent(CommentsStore.fileName)
        )
        let file = try await store.load(in: folder)
        XCTAssertEqual(file.items["README.md"]?.first?.authorId, "john_doe")
    }
    func testFolderStoreCanRelocateToANewFilesystemIdentityAndBack() async throws {
        let destinationFolder = folder.deletingLastPathComponent()
            .appendingPathComponent("rbwm-comments-destination-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: destinationFolder) }

        try await store.addComment(makeComment("Move with folder"), toItemNamed: "inside.txt", in: folder)
        let sourceStoreURL = store.fileURL(in: folder)
        let destinationStoreURL = store.fileURL(in: destinationFolder)
        XCTAssertNotEqual(sourceStoreURL, destinationStoreURL)

        try await store.moveFolderStore(from: sourceStoreURL, to: destinationStoreURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceStoreURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destinationStoreURL.path))
        let movedComments = try await store.load(in: destinationFolder)
        XCTAssertEqual(movedComments.items["inside.txt"]?.first?.text, "Move with folder")

        try await store.moveFolderStore(from: destinationStoreURL, to: sourceStoreURL)
        let restoredComments = try await store.load(in: folder)
        XCTAssertEqual(restoredComments.items["inside.txt"]?.first?.text, "Move with folder")
    }

    func testFolderStoreRelocationRefusesToOverwriteAnotherRecord() async throws {
        let destinationFolder = folder.deletingLastPathComponent()
            .appendingPathComponent("rbwm-comments-collision-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: destinationFolder) }

        try await store.addComment(makeComment("Source"), toItemNamed: "a.txt", in: folder)
        try await store.addComment(makeComment("Destination"), toItemNamed: "b.txt", in: destinationFolder)

        do {
            try await store.moveFolderStore(
                from: store.fileURL(in: folder),
                to: store.fileURL(in: destinationFolder)
            )
            XCTFail("A distinct destination comments record must never be overwritten.")
        } catch let error as CommentsError {
            guard case .relocationConflict = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
        }
        let sourceComments = try await store.load(in: folder)
        let destinationComments = try await store.load(in: destinationFolder)
        XCTAssertEqual(sourceComments.items["a.txt"]?.first?.text, "Source")
        XCTAssertEqual(destinationComments.items["b.txt"]?.first?.text, "Destination")
    }

    func testCommentsFollowSameVolumeFolderRename() async throws {
        let parent = folder.deletingLastPathComponent()
        let renamed = parent.appendingPathComponent("rbwm-comments-renamed-\\(UUID().uuidString)", isDirectory: true)
        try await store.addComment(makeComment("Folder note"), toItemNamed: "inside.txt", in: folder)
        let originalStoreURL = store.fileURL(in: folder)

        try FileManager.default.moveItem(at: folder, to: renamed)
        let loaded = try await store.load(in: renamed)

        XCTAssertEqual(store.fileURL(in: renamed), originalStoreURL)
        XCTAssertEqual(loaded.items["inside.txt"]?.first?.text, "Folder note")
        try FileManager.default.moveItem(at: renamed, to: folder)
    }

    func testOldCanonicalPathStoreMigratesToStableIdentityOnRead() async throws {
        try await store.addComment(makeComment("Legacy private record"), toItemNamed: "inside.txt", in: folder)
        let identityURL = store.fileURL(in: folder)
        let canonicalPath = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let hash = canonicalPath.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { partial, byte in
            (partial ^ UInt64(byte)) &* 1_099_511_628_211
        }
        let oldPathURL = storeRoot.appendingPathComponent(String(format: "%016llx", hash) + ".json")
        try FileManager.default.copyItem(at: identityURL, to: oldPathURL)
        try FileManager.default.removeItem(at: identityURL)

        let loaded = try await store.load(in: folder)

        XCTAssertEqual(loaded.items["inside.txt"]?.first?.text, "Legacy private record")
        XCTAssertTrue(FileManager.default.fileExists(atPath: identityURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldPathURL.path))
    }

}
