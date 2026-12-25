import XCTest
@testable import RBWM

/// Git discovery and porcelain-v2 parsing are exercised without modifying a repository.
final class GitServiceTests: XCTestCase {
    private static var fixturesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    private func makeRepository() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-git-paths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try runGit(["init", "--quiet", "--initial-branch=main"], in: folder)
        try runGit(["config", "user.name", "RBWM Test"], in: folder)
        try runGit(["config", "user.email", "rbwm-tests@example.invalid"], in: folder)
        return folder
    }

    private func runGit(_ arguments: [String], in folder: URL) throws {
        guard let gitURL = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "GitServiceTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "git \(arguments.first ?? "command") failed."]
            )
        }
    }

    func testMissingOverrideFallsThroughToSearchOrder() {
        let found = GitService.locateGit(overridePath: "/definitely/not/here/git")
        XCTAssertNotEqual(found?.path, "/definitely/not/here/git")
    }

    func testOverrideCanBeUsedWhenItIsTheSelectedBinary() throws {
        let git = try XCTUnwrap(GitService.locateGit())
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: git.path))
        XCTAssertEqual(GitService.locateGit(overridePath: git.path)?.path, git.path)
    }

    func testPorcelainFixturesExist() {
        let names = ["porcelain_v2_modified.txt", "porcelain_v2_renamed.txt", "porcelain_v2_conflicted.txt",
                     "porcelain_v2_detached.txt", "porcelain_v2_no_upstream.txt"]
        for name in names {
            XCTAssertTrue(FileManager.default.fileExists(atPath: Self.fixturesURL.appendingPathComponent(name).path), name)
        }
    }

    func testLiveGitStatusStageAndRenamePreserveSpecialFilenames() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        let initial = root.appendingPathComponent("initial.txt")
        try Data("tracked content\n".utf8).write(to: initial)
        try runGit(["add", "--", "initial.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)

        let newlineName = "report\nfinal.txt"
        let tabName = "column\tname.txt"
        try Data("new file\n".utf8).write(to: root.appendingPathComponent(newlineName))
        try Data("tab file\n".utf8).write(to: root.appendingPathComponent(tabName))

        let service = GitService()
        guard let initialStatus = try await service.status(for: root) else {
            XCTFail("The temporary repository should be detected.")
            return
        }
        XCTAssertEqual(initialStatus.branch, "main")
        XCTAssertFalse(initialStatus.shortHead.isEmpty)
        XCTAssertEqual(initialStatus.entries.count, 2)
        XCTAssertTrue(initialStatus.entries.contains { $0.path == newlineName && $0.isUntracked })
        XCTAssertTrue(initialStatus.entries.contains { $0.path == tabName && $0.isUntracked })

        try await service.stage(newlineName, in: root)
        try runGit(["mv", "--", "initial.txt", "renamed\ninitial.txt"], in: root)

        guard let stagedStatus = try await service.status(for: root) else {
            XCTFail("The temporary repository should still be detected.")
            return
        }
        XCTAssertEqual(stagedStatus.branch, "main")
        XCTAssertFalse(stagedStatus.shortHead.isEmpty)
        XCTAssertTrue(stagedStatus.entries.contains { $0.path == newlineName && $0.index == .added })
        XCTAssertTrue(stagedStatus.entries.contains { $0.path == tabName && $0.isUntracked })
        XCTAssertTrue(stagedStatus.entries.contains { $0.path == "renamed\ninitial.txt" && $0.index == .renamed })
        XCTAssertFalse(stagedStatus.entries.contains { $0.path == "initial.txt" })
    }

    func testPorcelainV2ParserReadsBranchCountsAndFileStatuses() {
        let output = """
        # branch.oid abc12345
        # branch.head main
        # branch.upstream origin/main
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 aaa bbb src/App.swift
        1 M. N... 100644 100644 100644 aaa bbb README.md
        ? new file.txt
        u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.txt
        """
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(output, root: root)
        XCTAssertEqual(status.branch, "main")
        XCTAssertEqual(status.shortHead, "abc12345")
        XCTAssertEqual(status.upstream, "origin/main")
        XCTAssertEqual(status.ahead, 2)
        XCTAssertEqual(status.behind, 1)
        XCTAssertEqual(status.entries.count, 4)
        XCTAssertTrue(status.entries.contains { $0.path == "new file.txt" && $0.isUntracked })
        XCTAssertTrue(status.entries.contains { $0.path == "conflict.txt" && $0.isConflicted })
    }

    func testPorcelainV2RenameUsesDestinationPath() {
        let output = "2 R. N... 100644 100644 100644 aaa bbb R100 renamed file.swift\told file.swift\n"
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(output, root: root)
        XCTAssertEqual(status.entries.first?.path, "renamed file.swift")
        XCTAssertEqual(status.entries.first?.index, .renamed)
    }

    func testNULPorcelainParsesNewlineHeadersBeforeFileEntries() {
        let output = [
            "# branch.oid 0123456789abcdef0123456789abcdef01234567",
            "# branch.head feature/special-paths",
            "# branch.upstream origin/feature/special-paths",
            "# branch.ab +2 -3"
        ].joined(separator: "\n") + "\n"
            + ["? first\nfile.txt", "? second\tfile.txt"].joined(separator: "\0")
            + "\0"
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(output, root: root)

        XCTAssertEqual(status.branch, "feature/special-paths")
        XCTAssertEqual(status.shortHead, "01234567")
        XCTAssertEqual(status.upstream, "origin/feature/special-paths")
        XCTAssertEqual(status.ahead, 2)
        XCTAssertEqual(status.behind, 3)
        XCTAssertEqual(status.entries.map(\.path), ["first\nfile.txt", "second\tfile.txt"])
        XCTAssertTrue(status.entries.allSatisfy(\.isUntracked))
    }

    func testNULPorcelainPreservesNewlineAndTabCharactersInPaths() {
        let output = [
            "# branch.head main",
            "? report\nfinal.txt",
            "2 R. N... 100644 100644 100644 aaa bbb R100 renamed\twith tab.txt",
            "old name.txt"
        ].joined(separator: "\0")
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(output, root: root)

        XCTAssertEqual(status.branch, "main")
        XCTAssertTrue(status.entries.contains { $0.path == "report\nfinal.txt" && $0.isUntracked })
        XCTAssertTrue(status.entries.contains { $0.path == "renamed\twith tab.txt" && $0.index == .renamed })
        XCTAssertEqual(status.entries.count, 2)
    }

    func testPorcelainParserMarksUnpushedPathsWhenProvided() {
        let output = """
        # branch.head main
        1 .M N... 100644 100644 100644 aaa bbb src/App.swift
        1 M. N... 100644 100644 100644 aaa bbb README.md
        """
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(output, root: root, unpushedPaths: ["README.md"])
        XCTAssertTrue(status.entries.first { $0.path == "README.md" }?.isUnpushed == true)
        XCTAssertFalse(status.entries.first { $0.path == "src/App.swift" }?.isUnpushed ?? true)
    }

    func testEntryLookupUsesRepositoryRelativePath() {
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let entries = (0..<2_000).map { index in
            GitEntry(
                path: "Sources/File\(index).swift",
                index: nil,
                worktree: .modified,
                isUntracked: false,
                isConflicted: false,
                isUnpushed: false,
                modifiedDate: nil
            )
        }
        let status = GitStatus(
            root: root,
            repoName: "repo",
            branch: "main",
            shortHead: nil,
            upstream: nil,
            ahead: 0,
            behind: 0,
            entries: entries
        )

        XCTAssertEqual(status.entry(for: root.appendingPathComponent("Sources/File1999.swift"))?.path,
                       "Sources/File1999.swift")
        XCTAssertNil(status.entry(for: root.appendingPathComponent("README.md")))
    }

    func testGitPillShowsOutgoingCommitsAsChanges() {
        let status = GitStatus(
            root: URL(fileURLWithPath: "/tmp/repo"),
            repoName: "repo",
            branch: "main",
            shortHead: "abc12345",
            upstream: "origin/main",
            ahead: 1,
            behind: 0,
            entries: []
        )
        XCTAssertEqual(status.pillState, .changes)
    }

    func testUnpushedPathIsMappedToItsRepositoryRelativeURL() {
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus("# branch.head main\n", root: root, unpushedPaths: ["Sources/App.swift"])
        XCTAssertTrue(status.isUnpushed(root.appendingPathComponent("Sources/App.swift")))
        XCTAssertFalse(status.isUnpushed(root.appendingPathComponent("Sources/Other.swift")))
    }

    func testDetachedHeadUsesShortHashInsteadOfBranch() {
        let output = "# branch.oid 0123456789abcdef\n# branch.head (detached)\n"
        let status = GitService.parseStatus(output, root: URL(fileURLWithPath: "/tmp/repo"))
        XCTAssertNil(status.branch)
        XCTAssertEqual(status.shortHead, "01234567")
    }

    func testFolderSummaryIncludesCleanFilesInOutgoingCommits() {
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(
            "# branch.head main\n",
            root: root,
            unpushedPaths: ["Sources/App.swift", "Sources/Model.swift", "README.md"]
        )
        let summary = status.folderSummary(for: root.appendingPathComponent("Sources", isDirectory: true))
        XCTAssertEqual(summary?.unpushed, 2)
        XCTAssertEqual(summary?.headline, "✓✓ 2 unpushed")
    }

    func testGitFolderSummaryUsesRepositoryRootPrefixSafely() {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let status = GitService.parseStatus(
            "# branch.head main\n",
            root: root,
            unpushedPaths: ["Users/test/App.swift"]
        )
        let summary = status.folderSummary(for: URL(fileURLWithPath: "/Users/test", isDirectory: true))
        XCTAssertEqual(summary?.unpushed, 1)
    }

    func testExplicitGitOverrideTakesPriorityOverSystemGit() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-git-override-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let customGit = directory.appendingPathComponent("git")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: customGit)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: customGit.path)

        XCTAssertEqual(GitService.locateGit(overridePath: customGit.path)?.path, customGit.path)
    }

    func testGitPillStateDistinguishesCleanChangesAndConflicts() {
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let clean = GitStatus(
            root: root, repoName: "repo", branch: "main", shortHead: "abc12345",
            upstream: "origin/main", ahead: 0, behind: 1, entries: []
        )
        let changed = GitStatus(
            root: root, repoName: "repo", branch: "main", shortHead: "abc12345",
            upstream: "origin/main", ahead: 0, behind: 0,
            entries: [GitEntry(
                path: "file.txt", index: nil, worktree: .modified,
                isUntracked: false, isConflicted: false, isUnpushed: false, modifiedDate: nil
            )]
        )
        let conflicted = GitStatus(
            root: root, repoName: "repo", branch: "main", shortHead: "abc12345",
            upstream: "origin/main", ahead: 0, behind: 0,
            entries: [GitEntry(
                path: "conflict.txt", index: .modified, worktree: .modified,
                isUntracked: false, isConflicted: true, isUnpushed: false, modifiedDate: nil
            )]
        )

        XCTAssertEqual(clean.pillState, .clean)
        XCTAssertEqual(changed.pillState, .changes)
        XCTAssertEqual(conflicted.pillState, .conflicts)
    }

}
