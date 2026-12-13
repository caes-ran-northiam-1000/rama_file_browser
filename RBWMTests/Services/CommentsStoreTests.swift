import XCTest
@testable import RBWM

/// Comment file round trips, cross-instance concurrency, corruption and version checks.
final class CommentsStoreTests: XCTestCase {
    private var folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-comments-initial", isDirectory: true)
    private let store = CommentsStore()

    private static var fixturesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-comments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeComment(_ text: String) -> Comment {
        Comment(id: UUID(), authorId: "tester", authorName: "Tester",
                createdAt: Date(), editedAt: nil, text: text, replies: [])
    }

    func testMissingFileLoadsAsEmpty() async throws {
        let file = try await store.load(in: folder)
        XCTAssertTrue(file.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: CommentsStore.fileURL(in: folder).path))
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
        let targetFolder = folder
        let comments = (0..<count).map { makeComment("comment \($0)") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for comment in comments {
                group.addTask {
                    try await CommentsStore().addComment(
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
        XCTAssertFalse(FileManager.default.fileExists(atPath: CommentsStore.fileURL(in: folder).path))
    }

    func testReplyCanBeEditedAndDeletedByItsAuthor() async throws {
        let root = makeComment("Root")
        let reply = Comment(id: UUID(), authorId: NSUserName(), authorName: "Current User",
                            createdAt: Date(), editedAt: nil, text: "Original reply", replies: [])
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
        let reply = Comment(id: UUID(), authorId: "somebody-else", authorName: "Someone Else",
                            createdAt: Date(), editedAt: nil, text: "Their reply", replies: [])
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

    func testCorruptFileThrowsAndIsNotOverwritten() async throws {
        let corrupt = try Data(contentsOf: Self.fixturesURL.appendingPathComponent("rbwm-comments_corrupt.json"))
        let target = CommentsStore.fileURL(in: folder)
        try corrupt.write(to: target)
        do {
            _ = try await store.load(in: folder)
            XCTFail("Expected unreadable error")
        } catch { XCTAssertEqual(error as? CommentsError, .unreadable(target)) }
        XCTAssertEqual(try Data(contentsOf: target), corrupt)
    }

    func testUnknownVersionIsRejected() async throws {
        try Data(#"{ "version": 2, "items": {} }"#.utf8).write(to: CommentsStore.fileURL(in: folder))
        do {
            _ = try await store.load(in: folder)
            XCTFail("Expected version rejection")
        } catch { XCTAssertNotNil(error as? CommentsError) }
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

    func testValidFixtureLoads() async throws {
        try FileManager.default.copyItem(
            at: Self.fixturesURL.appendingPathComponent("rbwm-comments_v1.json"),
            to: CommentsStore.fileURL(in: folder)
        )
        let file = try await store.load(in: folder)
        XCTAssertEqual(file.items["README.md"]?.first?.authorId, "john_doe")
    }
}
