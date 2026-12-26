import XCTest
@testable import RBWM

final class GitRemoteBranchManagementTests: XCTestCase {
    private struct RepositoryPair {
        let root: URL
        let local: URL
        let remote: URL
    }

    func testCreateRemoteBranchFromCommitAndRefuseExistingName() async throws {
        let pair = try makeRepositoryPair()
        defer { try? FileManager.default.removeItem(at: pair.root) }
        let service = GitService()

        try await service.createRemoteBranch("published", from: "main", on: "origin", in: pair.local)

        let branches = try await service.branches(in: pair.local)
        XCTAssertTrue(branches.contains { $0.name == "origin/published" })
        let publishedHead = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/published"],
            in: pair.local
        )
        let mainHead = try gitOutput(["rev-parse", "main"], in: pair.local)
        XCTAssertEqual(publishedHead, mainHead)

        do {
            try await service.createRemoteBranch("main", from: "main", on: "origin", in: pair.local)
            XCTFail("Creating a branch over an existing remote ref should fail.")
        } catch let error as GitServiceError {
            guard case .remoteBranchAlreadyExists("main") = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRenameRemoteBranchUpdatesLocalTrackingBranchAtomically() async throws {
        let pair = try makeRepositoryPair()
        defer { try? FileManager.default.removeItem(at: pair.root) }
        let service = GitService()
        try await service.createBranch("feature", from: "main", checkout: false, in: pair.local)
        try await service.publishBranch("feature", to: "origin", in: pair.local)
        let oldHead = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/feature"],
            in: pair.local
        )

        try await service.renameRemoteBranch(
            "feature",
            to: "renamed/feature",
            on: "origin",
            in: pair.local
        )

        let remoteRefs = try gitOutput(
            ["--git-dir", pair.remote.path, "for-each-ref", "--format=%(refname)", "refs/heads"],
            in: pair.local
        )
        XCTAssertTrue(remoteRefs.contains("refs/heads/renamed/feature"))
        XCTAssertFalse(remoteRefs.contains("refs/heads/feature"))
        let newHead = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/renamed/feature"],
            in: pair.local
        )
        XCTAssertEqual(newHead, oldHead)

        let branches = try await service.branches(in: pair.local)
        XCTAssertTrue(branches.contains { $0.name == "origin/renamed/feature" })
        XCTAssertFalse(branches.contains { $0.name == "origin/feature" })
        XCTAssertEqual(branches.first { $0.name == "feature" }?.upstream, "origin/renamed/feature")
    }

    func testDeleteRemoteBranchRemovesItsTrackingRef() async throws {
        let pair = try makeRepositoryPair()
        defer { try? FileManager.default.removeItem(at: pair.root) }
        let service = GitService()
        try await service.createBranch("feature", from: "main", checkout: false, in: pair.local)
        try await service.publishBranch("feature", to: "origin", in: pair.local)

        try await service.deleteRemoteBranch("feature", from: "origin", in: pair.local)

        let remoteRefs = try gitOutput(
            ["--git-dir", pair.remote.path, "for-each-ref", "--format=%(refname)", "refs/heads"],
            in: pair.local
        )
        XCTAssertFalse(remoteRefs.contains("refs/heads/feature"))
        let branches = try await service.branches(in: pair.local)
        XCTAssertFalse(branches.contains { $0.name == "origin/feature" })
    }

    func testFetchAllPrunesDeletedRemoteTrackingBranches() async throws {
        let pair = try makeRepositoryPair()
        defer { try? FileManager.default.removeItem(at: pair.root) }
        let service = GitService()
        try await service.createRemoteBranch("deleted", from: "main", on: "origin", in: pair.local)
        let beforeFetch = try await service.branches(in: pair.local)
        XCTAssertTrue(beforeFetch.contains { $0.name == "origin/deleted" })

        try runGit(["--git-dir", pair.remote.path, "update-ref", "-d", "refs/heads/deleted"], in: pair.local)
        try await service.fetchAll(in: pair.local)

        let afterFetch = try await service.branches(in: pair.local)
        XCTAssertFalse(afterFetch.contains { $0.name == "origin/deleted" })
    }

    func testCompareLocalBranchesReportsAheadAndBehindCounts() async throws {
        let pair = try makeRepositoryPair()
        defer { try? FileManager.default.removeItem(at: pair.root) }
        let service = GitService()

        try await service.createBranch("left", from: "main", checkout: true, in: pair.local)
        try Data("left\n".utf8).write(to: pair.local.appendingPathComponent("left.txt"))
        try runGit(["add", "--", "left.txt"], in: pair.local)
        try runGit(["commit", "--quiet", "-m", "Left commit"], in: pair.local)

        try await service.checkoutBranch("main", in: pair.local)
        try await service.createBranch("right", from: "main", checkout: true, in: pair.local)
        try Data("right\n".utf8).write(to: pair.local.appendingPathComponent("right.txt"))
        try runGit(["add", "--", "right.txt"], in: pair.local)
        try runGit(["commit", "--quiet", "-m", "Right commit"], in: pair.local)

        let branches = try await service.branches(in: pair.local)
        let left = try XCTUnwrap(branches.first { $0.name == "left" })
        let right = try XCTUnwrap(branches.first { $0.name == "right" })
        let comparison = try await service.compareBranch(left, to: right, in: pair.local)

        XCTAssertEqual(comparison.branchName, "right")
        XCTAssertEqual(comparison.ahead, 1)
        XCTAssertEqual(comparison.behind, 1)
    }

    private func makeRepositoryPair() throws -> RepositoryPair {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-remote-branches-\(UUID().uuidString)", isDirectory: true)
        let local = root.appendingPathComponent("local", isDirectory: true)
        let remote = root.appendingPathComponent("remote.git", isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        try runGit(["init", "--quiet", "--initial-branch=main"], in: local)
        try runGit(["config", "user.name", "RBWM Test"], in: local)
        try runGit(["config", "user.email", "rbwm-tests@example.invalid"], in: local)
        try Data("base\n".utf8).write(to: local.appendingPathComponent("base.txt"))
        try runGit(["add", "--", "base.txt"], in: local)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: local)
        try runGit(["init", "--quiet", "--bare", "--initial-branch=main", remote.path], in: local)
        try runGit(["remote", "add", "origin", remote.path], in: local)
        try runGit(["push", "--quiet", "--set-upstream", "origin", "main"], in: local)
        return RepositoryPair(root: root, local: local, remote: remote)
    }

    private func runGit(_ arguments: [String], in directory: URL) throws {
        guard let gitURL = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "GitRemoteBranchManagementTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "Git command failed: \(arguments.first ?? "")"]
            )
        }
    }

    private func gitOutput(_ arguments: [String], in directory: URL) throws -> String {
        guard let gitURL = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "GitRemoteBranchManagementTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "Git command returned no usable output."]
            )
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
