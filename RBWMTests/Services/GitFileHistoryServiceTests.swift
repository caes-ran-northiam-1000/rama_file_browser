import Foundation
import XCTest
@testable import RBWM

final class GitFileHistoryServiceTests: XCTestCase {
    private func makeRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rbwm-file-history-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try runGit(["init", "--quiet", "--initial-branch=main"], in: root)
        try runGit(["config", "user.name", "First Author"], in: root)
        try runGit(["config", "user.email", "first@example.invalid"], in: root)
        try Data("first line\nsecond line\n".utf8).write(to: root.appendingPathComponent("old-name.txt"))
        try runGit(["add", "--", "old-name.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial file"], in: root)
        return root
    }

    private func runGit(_ arguments: [String], in root: URL) throws {
        guard let executable = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = root
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "GitFileHistoryServiceTests", code: Int(process.terminationStatus))
        }
    }

    func testHistoryFollowsRenameAndBlameAttributesLines() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        try runGit(["mv", "old-name.txt", "new-name.txt"], in: root)
        try Data("first line\nchanged line\n".utf8).write(to: root.appendingPathComponent("new-name.txt"))
        try runGit(["add", "--", "new-name.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Rename and edit"], in: root)

        let service = GitFileHistoryService()
        let history = try await service.history(for: "new-name.txt", in: root)
        let blame = try await service.blame(for: "new-name.txt", in: root)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?.subject, "Rename and edit")
        XCTAssertEqual(blame.count, 2)
        XCTAssertEqual(blame.map(\.content), ["first line", "changed line"])
        XCTAssertEqual(blame.first?.author, "First Author")
        XCTAssertTrue(blame.allSatisfy { !$0.commitHash.isEmpty })
    }

    func testBlameCanBeLimitedToOneLine() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = try await GitFileHistoryService().blame(for: "old-name.txt", lineRange: 2...2, in: root)
        XCTAssertEqual(lines.map(\.finalLine), [2])
        XCTAssertEqual(lines.first?.content, "second line")
    }

    func testUntrackedFilesHaveNoBlameHistory() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("new\n".utf8).write(to: root.appendingPathComponent("new.txt"))
        do {
            _ = try await GitFileHistoryService().blame(for: "new.txt", in: root)
            XCTFail("Untracked files must not pretend to have committed line attribution.")
        } catch let error as GitFileHistoryError {
            XCTAssertEqual(error, .notTracked("new.txt"))
        }
    }
}
