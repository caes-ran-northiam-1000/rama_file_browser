import XCTest
@testable import RBWM

/// Git discovery and porcelain-v2 parsing are exercised without modifying a repository.
final class GitServiceTests: XCTestCase {
    private struct PublishedRemote {
        let local: URL
        let peer: URL
        let remote: URL
    }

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

    private func gitOutput(_ arguments: [String], in folder: URL) throws -> String {
        guard let gitURL = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = folder
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "GitServiceTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "git \(arguments.first ?? "command") failed."]
            )
        }
        guard let output = String(bytes: data, encoding: .utf8) else {
            throw NSError(
                domain: "GitServiceTests",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Git returned output that was not valid UTF-8."]
            )
        }
        return output.trimmingCharacters(in: .newlines)
    }

    private func writeFile(_ name: String, content: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }

    private func makePublishedRemote() throws -> PublishedRemote {
        let local = try makeRepository()
        let suffix = UUID().uuidString
        let remote = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-git-remote-\(suffix).git", isDirectory: true)
        let peer = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-git-peer-\(suffix)", isDirectory: true)

        try runGit(["init", "--quiet", "--bare", "--initial-branch=main", remote.path], in: local)
        _ = try writeFile("initial.txt", content: "base\n", in: local)
        try runGit(["add", "--", "initial.txt"], in: local)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: local)
        try runGit(["remote", "add", "origin", remote.path], in: local)
        try runGit(["push", "--quiet", "-u", "origin", "main"], in: local)
        try runGit(["clone", "--quiet", remote.path, peer.path], in: local)
        try runGit(["config", "user.name", "RBWM Test"], in: peer)
        try runGit(["config", "user.email", "rbwm-tests@example.invalid"], in: peer)
        return PublishedRemote(local: local, peer: peer, remote: remote)
    }

    private func removeRemotePair(_ pair: PublishedRemote) {
        try? FileManager.default.removeItem(at: pair.local)
        try? FileManager.default.removeItem(at: pair.peer)
        try? FileManager.default.removeItem(at: pair.remote)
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
        XCTAssertFalse(initialStatus.shortHead?.isEmpty ?? true)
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
        XCTAssertFalse(stagedStatus.shortHead?.isEmpty ?? true)
        XCTAssertTrue(stagedStatus.entries.contains { $0.path == newlineName && $0.index == .added })
        XCTAssertTrue(stagedStatus.entries.contains { $0.path == tabName && $0.isUntracked })
        XCTAssertTrue(stagedStatus.entries.contains { $0.path == "renamed\ninitial.txt" && $0.index == .renamed })
        XCTAssertFalse(stagedStatus.entries.contains { $0.path == "initial.txt" })
    }

    func testStageUnstageAndTrackedDiscardPreserveTheIndex() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeFile("tracked.txt", content: "base\n", in: root)
        try runGit(["add", "--", "tracked.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)

        let service = GitService()
        try Data("staged version\n".utf8).write(to: file)
        try await service.stage("tracked.txt", in: root)
        try Data("unstaged version\n".utf8).write(to: file)
        try await service.discardTrackedChanges("tracked.txt", in: root)
        XCTAssertEqual(try Data(contentsOf: file), Data("staged version\n".utf8))

        let stagedStatus = try await service.status(for: root)
        XCTAssertEqual(stagedStatus?.entries.first?.index, .modified)
        XCTAssertNil(stagedStatus?.entries.first?.worktree)

        try await service.unstage("tracked.txt", in: root)
        let unstagedStatus = try await service.status(for: root)
        XCTAssertNil(unstagedStatus?.entries.first?.index)
        XCTAssertEqual(unstagedStatus?.entries.first?.worktree, .modified)
    }

    func testStageAllIncludesTrackedAndUntrackedChanges() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let tracked = try writeFile("tracked.txt", content: "base\n", in: root)
        try runGit(["add", "--", "tracked.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)
        try Data("changed\n".utf8).write(to: tracked)
        _ = try writeFile("new.txt", content: "new\n", in: root)

        let service = GitService()
        try await service.stageAll(in: root)

        let status = try await service.status(for: root)
        XCTAssertEqual(status?.entries.count, 2)
        XCTAssertTrue(status?.entries.allSatisfy { $0.index != nil } == true)
        XCTAssertTrue(status?.entries.contains { $0.path == "new.txt" && $0.index == .added } == true)
    }

    func testListsLocalBranchesAndRemotesAndSwitchesBranches() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeFile("initial.txt", content: "initial\n", in: root)
        try runGit(["add", "--", "initial.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)
        try runGit(["branch", "feature"], in: root)

        let service = GitService()
        let branches = try await service.localBranches(in: root)
        let remotes = try await service.remotes(in: root)
        XCTAssertEqual(Set(branches), Set(["main", "feature"]))
        XCTAssertTrue(remotes.isEmpty)

        try await service.checkoutBranch("feature", in: root)
        let status = try await service.status(for: root)
        XCTAssertEqual(status?.branch, "feature")
    }

    func testBranchManagementListsRemoteTrackingAndSupportsCreateRenameUpstreamAndDelete() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        let service = GitService()

        try await service.createBranch("feature/start", from: "main", checkout: false, in: pair.local)
        var branches = try await service.branches(in: pair.local)
        let main = try XCTUnwrap(branches.first { $0.name == "main" && !$0.isRemote })
        let originMain = try XCTUnwrap(branches.first { $0.name == "origin/main" && $0.isRemote })
        let feature = try XCTUnwrap(branches.first { $0.name == "feature/start" })
        XCTAssertTrue(main.isCurrent)
        XCTAssertEqual(main.upstream, "origin/main")
        XCTAssertEqual(originMain.fullName, "refs/remotes/origin/main")
        XCTAssertFalse(feature.isCurrent)

        try await service.renameBranch("feature/start", to: "feature/renamed", in: pair.local)
        try await service.setUpstream(for: "feature/renamed", to: "origin/main", in: pair.local)
        branches = try await service.branches(in: pair.local)
        XCTAssertEqual(branches.first { $0.name == "feature/renamed" }?.upstream, "origin/main")

        try await service.deleteBranch("feature/renamed", in: pair.local)
        let branchesAfterDelete = try await service.branches(in: pair.local)
        XCTAssertFalse(branchesAfterDelete.contains { $0.name == "feature/renamed" })
    }

    func testCheckoutRemoteBranchCreatesTrackingLocalBranch() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        try runGit(["switch", "--create", "feature/remote"], in: pair.peer)
        _ = try writeFile("remote.txt", content: "remote\n", in: pair.peer)
        try runGit(["add", "--", "remote.txt"], in: pair.peer)
        try runGit(["commit", "--quiet", "-m", "Remote feature"], in: pair.peer)
        try runGit(["push", "--quiet", "--set-upstream", "origin", "feature/remote"], in: pair.peer)

        let service = GitService()
        try await service.fetchAll(in: pair.local)
        let branches = try await service.branches(in: pair.local)
        let remoteBranch = try XCTUnwrap(branches.first { $0.name == "origin/feature/remote" })
        try await service.checkoutRemoteBranch(remoteBranch.name, in: pair.local)

        let status = try await service.status(for: pair.local)
        XCTAssertEqual(status?.branch, "feature/remote")
        XCTAssertEqual(status?.upstream, "origin/feature/remote")
    }

    func testBringMergesSelectedLocalAndRemoteBranchesIntoTarget() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        let service = GitService()

        try await service.createBranch("local-source", from: "main", checkout: true, in: pair.local)
        _ = try writeFile("local-source.txt", content: "local\n", in: pair.local)
        try runGit(["add", "--", "local-source.txt"], in: pair.local)
        try runGit(["commit", "--quiet", "-m", "Local source"], in: pair.local)
        try await service.checkoutBranch("main", in: pair.local)

        try runGit(["switch", "--create", "remote-source"], in: pair.peer)
        _ = try writeFile("remote-source.txt", content: "remote\n", in: pair.peer)
        try runGit(["add", "--", "remote-source.txt"], in: pair.peer)
        try runGit(["commit", "--quiet", "-m", "Remote source"], in: pair.peer)
        try runGit(["push", "--quiet", "--set-upstream", "origin", "remote-source"], in: pair.peer)

        try await service.fetchAll(in: pair.local)
        let branches = try await service.branches(in: pair.local)
        let target = try XCTUnwrap(branches.first { $0.name == "main" && !$0.isRemote })
        let localSource = try XCTUnwrap(branches.first { $0.name == "local-source" })
        let remoteSource = try XCTUnwrap(branches.first { $0.name == "origin/remote-source" })

        try await service.bringBranches([localSource, remoteSource], into: target, in: pair.local)

        let status = try await service.status(for: pair.local)
        XCTAssertEqual(status?.branch, "main")
        XCTAssertTrue(status?.entries.isEmpty == true)
        XCTAssertEqual(try String(contentsOf: pair.local.appendingPathComponent("local-source.txt"), encoding: .utf8), "local\n")
        XCTAssertEqual(try String(contentsOf: pair.local.appendingPathComponent("remote-source.txt"), encoding: .utf8), "remote\n")
    }

    func testBringRefusesDirtyWorktreeWithoutSwitchingBranches() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeFile("base.txt", content: "base\n", in: root)
        try runGit(["add", "--", "base.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)
        try runGit(["branch", "source"], in: root)
        _ = try writeFile("uncommitted.txt", content: "keep me\n", in: root)

        let service = GitService()
        let branches = try await service.branches(in: root)
        let target = try XCTUnwrap(branches.first { $0.name == "main" })
        let source = try XCTUnwrap(branches.first { $0.name == "source" })

        do {
            try await service.bringBranches([source], into: target, in: root)
            XCTFail("Bring must refuse a dirty working tree.")
        } catch let error as GitServiceError {
            XCTAssertTrue(error.localizedDescription.contains("Commit or stash"))
        }
        XCTAssertEqual(try gitOutput(["branch", "--show-current"], in: root), "main")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("uncommitted.txt").path))
    }

    func testBringStopsOnConflictAndReportsEarlierSuccessfulMerges() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let tracked = try writeFile("shared.txt", content: "base\n", in: root)
        try runGit(["add", "--", "shared.txt"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)

        try runGit(["switch", "--create", "source-one"], in: root)
        try Data("one\n".utf8).write(to: tracked)
        try runGit(["commit", "--all", "--quiet", "-m", "Source one"], in: root)
        try runGit(["switch", "main"], in: root)

        try runGit(["switch", "--create", "source-two"], in: root)
        try Data("two\n".utf8).write(to: tracked)
        try runGit(["commit", "--all", "--quiet", "-m", "Source two"], in: root)
        try runGit(["switch", "main"], in: root)

        let service = GitService()
        let branches = try await service.branches(in: root)
        let target = try XCTUnwrap(branches.first { $0.name == "main" })
        let first = try XCTUnwrap(branches.first { $0.name == "source-one" })
        let conflicting = try XCTUnwrap(branches.first { $0.name == "source-two" })

        do {
            try await service.bringBranches([first, conflicting], into: target, in: root)
            XCTFail("Bring must stop when a selected source conflicts.")
        } catch let error as GitServiceError {
            guard case .bringMergeFailed(let source, let completedMerges, _) = error else {
                XCTFail("The merge failure should include Bring progress.")
                return
            }
            XCTAssertEqual(source, "source-two")
            XCTAssertEqual(completedMerges, 1)
            XCTAssertTrue(error.localizedDescription.contains("remain in the target"))
        }
        let status = try await service.status(for: root)
        XCTAssertEqual(status?.branch, "main")
        XCTAssertTrue(status?.entries.contains(where: \.isConflicted) == true)
    }

    func testBranchParserReadsTrackingCountsAndSkipsRemoteHead() {
        let local = [
            "refs/heads/topic", "topic", "abc123", "origin/topic",
            "[ahead 2, behind 3]", "*", "Topic summary"
        ].joined(separator: "\t")
        let remoteHead = [
            "refs/remotes/origin/HEAD", "origin/HEAD", "abc123", "", "", " ", "Remote HEAD"
        ].joined(separator: "\t")

        let branches = GitService.parseBranches([local, remoteHead].joined(separator: "\n"))

        XCTAssertEqual(branches.count, 1)
        XCTAssertEqual(branches.first?.ahead, 2)
        XCTAssertEqual(branches.first?.behind, 3)
        XCTAssertTrue(branches.first?.isCurrent == true)
    }

    func testPublishingBranchConfiguresItsUpstream() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        try runGit(["switch", "-c", "feature"], in: pair.local)

        let service = GitService()
        try await service.publishBranch(to: "origin", in: pair.local)

        let status = try await service.status(for: pair.local)
        XCTAssertEqual(status?.upstream, "origin/feature")
        let localHead = try gitOutput(["rev-parse", "HEAD"], in: pair.local)
        let remoteHead = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/feature"],
            in: pair.local
        )
        XCTAssertEqual(localHead, remoteHead)
    }

    func testPublishingUntrackedLocalBranchCreatesMatchingRemoteBranchAndUpstream() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        let service = GitService()
        try await service.createBranch("feature", from: "main", checkout: false, in: pair.local)

        try await service.setUpstreamOrPublishMatchingBranch("feature", to: "origin", in: pair.local)

        let branches = try await service.branches(in: pair.local)
        XCTAssertEqual(branches.first { $0.name == "feature" }?.upstream, "origin/feature")
        let localHead = try gitOutput(["rev-parse", "refs/heads/feature"], in: pair.local)
        let remoteHead = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/feature"],
            in: pair.local
        )
        XCTAssertEqual(localHead, remoteHead)
    }

    func testSetUpstreamUsesExistingMatchingRemoteBranchWithoutPushing() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }

        try runGit(["switch", "--create", "feature"], in: pair.peer)
        _ = try writeFile("remote-feature.txt", content: "remote\n", in: pair.peer)
        try runGit(["add", "--", "remote-feature.txt"], in: pair.peer)
        try runGit(["commit", "--quiet", "-m", "Remote feature"], in: pair.peer)
        try runGit(["push", "--quiet", "--set-upstream", "origin", "feature"], in: pair.peer)

        let service = GitService()
        try await service.createBranch("feature", from: "main", checkout: true, in: pair.local)
        _ = try writeFile("local-feature.txt", content: "local\n", in: pair.local)
        try runGit(["add", "--", "local-feature.txt"], in: pair.local)
        try runGit(["commit", "--quiet", "-m", "Local feature"], in: pair.local)
        try await service.checkoutBranch("main", in: pair.local)
        let remoteHeadBefore = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/feature"],
            in: pair.local
        )

        try await service.setUpstreamOrPublishMatchingBranch("feature", to: "origin", in: pair.local)

        let branches = try await service.branches(in: pair.local)
        let feature = try XCTUnwrap(branches.first { $0.name == "feature" })
        XCTAssertEqual(feature.upstream, "origin/feature")
        XCTAssertEqual(feature.ahead, 1)
        XCTAssertEqual(feature.behind, 1)
        let remoteHeadAfter = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/feature"],
            in: pair.local
        )
        XCTAssertEqual(remoteHeadAfter, remoteHeadBefore)
    }

    func testPushBranchUpdatesConfiguredUpstreamWhenNamesDiffer() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        try runGit(["push", "--quiet", "origin", "main:refs/heads/target-topic"], in: pair.local)

        let service = GitService()
        try await service.fetchAll(in: pair.local)
        try await service.createBranch("local-topic", from: "main", checkout: true, in: pair.local)
        _ = try writeFile("topic.txt", content: "topic\n", in: pair.local)
        try runGit(["add", "--", "topic.txt"], in: pair.local)
        try runGit(["commit", "--quiet", "-m", "Local topic"], in: pair.local)
        try await service.setUpstream(for: "local-topic", to: "origin/target-topic", in: pair.local)
        let branches = try await service.branches(in: pair.local)
        let branch = try XCTUnwrap(branches.first { $0.name == "local-topic" })

        try await service.pushBranch(
            branch.name,
            to: "origin",
            as: "target-topic",
            in: pair.local
        )

        let localHead = try gitOutput(["rev-parse", "refs/heads/local-topic"], in: pair.local)
        let remoteHead = try gitOutput(
            ["--git-dir", pair.remote.path, "rev-parse", "refs/heads/target-topic"],
            in: pair.local
        )
        XCTAssertEqual(localHead, remoteHead)
    }

    func testGitHubAskPassOnlyAnswersGitHubCredentialPrompts() {
        let credential = GitHubCredential(login: "x-access-token", token: "test-token")

        XCTAssertEqual(
            GitHubGitAskPass.answer(to: "Username for 'https://github.com':", credential: credential),
            "x-access-token"
        )
        XCTAssertEqual(
            GitHubGitAskPass.answer(to: "Password for 'https://x-access-token@github.com':", credential: credential),
            "test-token"
        )
        XCTAssertNil(
            GitHubGitAskPass.answer(to: "Password for 'https://gitlab.com':", credential: credential)
        )
        XCTAssertNil(
            GitHubGitAskPass.answer(to: "Password for 'https://github.com.evil.example':", credential: credential)
        )
        XCTAssertNil(
            GitHubGitAskPass.answer(to: "Password for 'https://github.com@evil.example':", credential: credential)
        )
        XCTAssertNil(
            GitHubGitAskPass.answer(to: "Password for 'http://github.com':", credential: credential)
        )
        XCTAssertNil(GitHubGitAskPass.answer(to: "Passphrase:", credential: credential))
    }

    func testGitServiceFastForwardPullAndPushUseLocalRemote() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        _ = try writeFile("peer.txt", content: "from peer\n", in: pair.peer)
        try runGit(["add", "--", "peer.txt"], in: pair.peer)
        try runGit(["commit", "--quiet", "-m", "Peer update"], in: pair.peer)
        try runGit(["push", "--quiet"], in: pair.peer)

        let service = GitService()
        try await service.pullFastForward(in: pair.local)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pair.local.appendingPathComponent("peer.txt").path))

        _ = try writeFile("local.txt", content: "from local\n", in: pair.local)
        try await service.stage("local.txt", in: pair.local)
        try await service.commit("Local update", in: pair.local)
        try await service.push(in: pair.local)

        let localHead = try gitOutput(["rev-parse", "HEAD"], in: pair.local)
        let remoteHead = try gitOutput(["--git-dir", pair.remote.path, "rev-parse", "refs/heads/main"], in: pair.local)
        XCTAssertEqual(localHead, remoteHead)
        let finalStatus = try await service.status(for: pair.local)
        XCTAssertEqual(finalStatus?.ahead, 0)
        XCTAssertEqual(finalStatus?.behind, 0)
        XCTAssertTrue(finalStatus?.entries.isEmpty == true)
    }

    func testGitServiceRejectsNonFastForwardPullWithoutChangingLocalHead() async throws {
        let pair = try makePublishedRemote()
        defer { removeRemotePair(pair) }
        _ = try writeFile("local-only.txt", content: "local\n", in: pair.local)
        try runGit(["add", "--", "local-only.txt"], in: pair.local)
        try runGit(["commit", "--quiet", "-m", "Local divergence"], in: pair.local)
        let localHead = try gitOutput(["rev-parse", "HEAD"], in: pair.local)

        _ = try writeFile("peer-only.txt", content: "peer\n", in: pair.peer)
        try runGit(["add", "--", "peer-only.txt"], in: pair.peer)
        try runGit(["commit", "--quiet", "-m", "Remote divergence"], in: pair.peer)
        try runGit(["push", "--quiet"], in: pair.peer)

        do {
            try await GitService().pullFastForward(in: pair.local)
            XCTFail("A divergent pull must not create a merge or reset local work.")
        } catch {
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("fast-forward"))
        }
        XCTAssertEqual(try gitOutput(["rev-parse", "HEAD"], in: pair.local), localHead)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pair.local.appendingPathComponent("local-only.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pair.local.appendingPathComponent("peer-only.txt").path))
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
            "# branch.oid 0123456789abcdef",
            "# branch.head main",
            "# branch.upstream origin/main",
            "# branch.ab +1 -2",
            "? report\nfinal.txt",
            "2 R. N... 100644 100644 100644 aaa bbb R100 renamed\twith tab.txt",
            "old name.txt"
        ].joined(separator: "\0")
        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let status = GitService.parseStatus(output, root: root)

        XCTAssertEqual(status.branch, "main")
        XCTAssertEqual(status.shortHead, "01234567")
        XCTAssertEqual(status.upstream, "origin/main")
        XCTAssertEqual(status.ahead, 1)
        XCTAssertEqual(status.behind, 2)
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
