import XCTest
@testable import RBWM

/// Comment file round trips, corrupt input and version checks (brief §8.5, §16).
final class CommentsStoreTests: XCTestCase {

    private var folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-comments-initial", isDirectory: true)
    private let store = CommentsStore()

    private static var fixturesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Services
            .deletingLastPathComponent()   // RBWMTests
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-comments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)  // best-effort cleanup of a temp folder
    }

    private func makeComment(_ text: String) -> Comment {
        Comment(id: UUID(), authorId: "tester", authorName: "Tester",
                createdAt: Date(timeIntervalSince1970: 1_765_000_000),
                editedAt: nil, text: text, replies: [])
    }

    func testMissingFileLoadsAsEmpty() async throws {
        let file = try await store.load(in: folder)
        XCTAssertTrue(file.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: CommentsStore.fileURL(in: folder).path),
                       "Nothing is written until the first comment is added (D8)")
    }

    func testCommentRoundTrip() async throws {
        try await store.addComment(makeComment("Hello"), toItemNamed: "README.md", in: folder)
        let file = try await store.load(in: folder)
        XCTAssertEqual(file.items["README.md"]?.first?.text, "Hello")
    }

    func testReplyAttachesToThreadRoot() async throws {
        let root = makeComment("Root")
        try await store.addComment(root, toItemNamed: "README.md", in: folder)
        try await store.addReply(makeComment("Reply"), toThread: root.id, itemNamed: "README.md", in: folder)

        let loaded = try await store.load(in: folder)
        let thread = try XCTUnwrap(loaded.items["README.md"]?.first)
        XCTAssertEqual(thread.replies.map(\.text), ["Reply"])
    }

    func testRenameMovesCommentsAndCanBeReversed() async throws {
        try await store.addComment(makeComment("Keep this note"), toItemNamed: "before.txt", in: folder)

        try await store.renameItem(from: "before.txt", to: "after.txt", in: folder)
        let afterRename = try await store.load(in: folder)
        XCTAssertNil(afterRename.items["before.txt"])
        XCTAssertEqual(afterRename.items["after.txt"]?.map(\.text), ["Keep this note"])

        try await store.renameItem(from: "after.txt", to: "before.txt", in: folder)
        let afterUndo = try await store.load(in: folder)
        XCTAssertNil(afterUndo.items["after.txt"])
        XCTAssertEqual(afterUndo.items["before.txt"]?.map(\.text), ["Keep this note"])
    }

    func testRenameDoesNotCreateCommentsFileWhenFolderHasNoComments() async throws {
        try await store.renameItem(from: "before.txt", to: "after.txt", in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: CommentsStore.fileURL(in: folder).path))
    }

    func testReplyCanBeEditedAndDeletedByItsAuthor() async throws {
        let root = makeComment("Root")
        let reply = Comment(
            id: UUID(), authorId: NSUserName(), authorName: "Current User",
            createdAt: Date(timeIntervalSince1970: 1_765_000_100), editedAt: nil,
            text: "Original reply", replies: []
        )
        try await store.addComment(root, toItemNamed: "thread.txt", in: folder)
        try await store.addReply(reply, toThread: root.id, itemNamed: "thread.txt", in: folder)
        try await store.editComment(reply.id, itemNamed: "thread.txt", text: "Edited reply", in: folder)

        let edited = try await store.load(in: folder)
        let savedReply = try XCTUnwrap(edited.items["thread.txt"]?.first?.replies.first)
        XCTAssertEqual(savedReply.text, "Edited reply")
        XCTAssertNotNil(savedReply.editedAt)

        try await store.deleteComment(reply.id, itemNamed: "thread.txt", in: folder)
        let deleted = try await store.load(in: folder)
        XCTAssertTrue(deleted.items["thread.txt"]?.first?.replies.isEmpty ?? false)
    }

    func testReplyCannotBeEditedOrDeletedByAnotherAuthor() async throws {
        let root = makeComment("Root")
        let reply = Comment(
            id: UUID(), authorId: "somebody-else", authorName: "Someone Else",
            createdAt: Date(timeIntervalSince1970: 1_765_000_100), editedAt: nil,
            text: "Their reply", replies: []
        )
        try await store.addComment(root, toItemNamed: "thread.txt", in: folder)
        try await store.addReply(reply, toThread: root.id, itemNamed: "thread.txt", in: folder)

        do {
            try await store.editComment(reply.id, itemNamed: "thread.txt", text: "Changed", in: folder)
            XCTFail("An author must not edit another person's reply")
        } catch {
            XCTAssertEqual(error as? CommentsError, .notAuthor)
        }
        do {
            try await store.deleteComment(reply.id, itemNamed: "thread.txt", in: folder)
            XCTFail("An author must not delete another person's reply")
        } catch {
            XCTAssertEqual(error as? CommentsError, .notAuthor)
        }
    }

    func testCorruptFileThrowsAndIsNotOverwritten() async throws {
        let corrupt = try Data(contentsOf: Self.fixturesURL.appendingPathComponent("rbwm-comments_corrupt.json"))
        let target = CommentsStore.fileURL(in: folder)
        try corrupt.write(to: target)

        do {
            _ = try await store.load(in: folder)
            XCTFail("Expected unreadable error")
        } catch {
            XCTAssertEqual(error as? CommentsError, .unreadable(target))
        }
        XCTAssertEqual(try Data(contentsOf: target), corrupt, "A corrupt file must never be overwritten")
    }

    func testUnknownVersionIsRejected() async throws {
        let future = Data(#"{ "version": 2, "items": {} }"#.utf8)
        try future.write(to: CommentsStore.fileURL(in: folder))
        do {
            _ = try await store.load(in: folder)
            XCTFail("Expected version rejection")
        } catch {
            XCTAssertNotNil(error as? CommentsError)
        }
    }

    func testMissingReplyTargetIsReported() async throws {
        do {
            try await store.addReply(
                makeComment("Reply"),
                toThread: UUID(),
                itemNamed: "missing.txt",
                in: folder
            )
            XCTFail("Adding a reply to a missing thread must fail.")
        } catch {
            XCTAssertEqual(error as? CommentsError, .targetNotFound)
        }
    }

    func testMissingEditAndDeleteTargetsAreReported() async throws {
        do {
            try await store.editComment(UUID(), itemNamed: "missing.txt", text: "Changed", in: folder)
            XCTFail("Editing a missing comment must fail.")
        } catch {
            XCTAssertEqual(error as? CommentsError, .targetNotFound)
        }

        do {
            try await store.deleteComment(UUID(), itemNamed: "missing.txt", in: folder)
            XCTFail("Deleting a missing comment must fail.")
        } catch {
            XCTAssertEqual(error as? CommentsError, .targetNotFound)
        }
    }

    func testValidFixtureLoads() async throws {
        let fixture = Self.fixturesURL.appendingPathComponent("rbwm-comments_v1.json")
        try FileManager.default.copyItem(at: fixture, to: CommentsStore.fileURL(in: folder))
        let file = try await store.load(in: folder)
        XCTAssertEqual(file.items["README.md"]?.first?.authorId, "john_doe")
    }

}
