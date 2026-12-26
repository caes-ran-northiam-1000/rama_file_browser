import Foundation
import XCTest
@testable import RBWM

final class GitWorktreeServiceTests: XCTestCase {
    private func makeRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rbwm-worktree-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try runGit(["init", "--quiet", "--initial-branch=main"], in: root)
        try runGit(["config", "user.name", "RBWM Test"], in: root)
        try runGit(["config", "user.email", "rbwm-tests@example.invalid"], in: root)
        try Data("base\n".utf8).write(to: root.appendingPathComponent("file.txt"))
        try runGit(["add", "--", "file.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)
        return root
    }

    private func runGit(_ arguments: [String], in root: URL) throws {
        guard let gitURL = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = root
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "GitWorktreeServiceTests", code: Int(process.terminationStatus))
        }
    }

    func testCreatesListsAndSafelyRemovesWorktree() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.deletingLastPathComponent().appendingPathComponent("rbwm-worktree-child-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: path) }
        let service = GitWorktreeService()
        try await service.addNewBranch(at: path, branch: "feature/worktree", in: root)
        let worktrees = try await service.list(in: root)
        XCTAssertEqual(worktrees.count, 2)
        XCTAssertEqual(worktrees.first(where: { $0.id == path.path })?.branch, "feature/worktree")
        try await service.remove(at: path, activeWorktree: root, in: root)
        let remaining = try await service.list(in: root)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testRefusesActiveAndDirtyWorktrees() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.deletingLastPathComponent().appendingPathComponent("rbwm-worktree-dirty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: path) }
        let service = GitWorktreeService()
        try await service.addNewBranch(at: path, branch: "dirty-worktree", in: root)
        do {
            try await service.remove(at: root, activeWorktree: root, in: root)
            XCTFail("The active worktree must be protected.")
        } catch let error as GitWorktreeError {
            XCTAssertEqual(error, .activeWorktree)
        }
        try Data("uncommitted\n".utf8).write(to: path.appendingPathComponent("dirty.txt"))
        do {
            try await service.remove(at: path, activeWorktree: root, in: root)
            XCTFail("A dirty worktree must be protected.")
        } catch let error as GitWorktreeError {
            XCTAssertEqual(error, .dirtyWorktree)
        }
    }

    func testRejectsExistingDestination() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try await GitWorktreeService().addNewBranch(at: root, branch: "duplicate", in: root)
            XCTFail("Existing destinations must not be overwritten.")
        } catch let error as GitWorktreeError {
            XCTAssertEqual(error, .invalidPath)
        }
    }

    func testParsesDetachedAndLockedRecords() {
        let parsed = GitWorktreeService.parse(
            "worktree /tmp/main\0HEAD abc\0branch refs/heads/main\0\0"
                + "worktree /tmp/detached\0HEAD def\0detached\0locked maintenance\0\0"
        )
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].branch, "main")
        XCTAssertTrue(parsed[1].isDetached)
        XCTAssertTrue(parsed[1].isLocked)
        XCTAssertEqual(parsed[1].lockReason, "maintenance")
    }
    func testRefusesWorktreesContainingIgnoredData() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let exclude = root.appendingPathComponent(".git/info/exclude")
        let existing = (try? String(contentsOf: exclude, encoding: .utf8)) ?? ""
        try (existing + "\nignored-cache/\n").write(to: exclude, atomically: true, encoding: .utf8)

        let path = root.deletingLastPathComponent()
            .appendingPathComponent("rbwm-worktree-ignored-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: path) }
        let service = GitWorktreeService()
        try await service.addNewBranch(at: path, branch: "ignored-worktree", in: root)

        let ignoredFolder = path.appendingPathComponent("ignored-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: ignoredFolder, withIntermediateDirectories: true)
        let protectedFile = ignoredFolder.appendingPathComponent("important.bin")
        try Data("keep me".utf8).write(to: protectedFile)

        do {
            try await service.remove(at: path, activeWorktree: root, in: root)
            XCTFail("Ignored data must be treated as dirty and protected.")
        } catch let error as GitWorktreeError {
            XCTAssertEqual(error, .dirtyWorktree)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: protectedFile.path))
    }

}
