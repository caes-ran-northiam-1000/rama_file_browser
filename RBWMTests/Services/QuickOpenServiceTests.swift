import Foundation
import XCTest

@testable import RBWM

final class QuickOpenServiceTests: XCTestCase {
    private func makeRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-quick-open-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try runGit(["init", "--quiet", "--initial-branch=main"], in: root)
        try runGit(["config", "user.name", "RBWM Test"], in: root)
        try runGit(["config", "user.email", "rbwm-tests@example.invalid"], in: root)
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
            throw NSError(
                domain: "QuickOpenServiceTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "Git command failed: \(arguments.first ?? "")"]
            )
        }
    }

    func testIndexIncludesTrackedAndUnignoredFilesButExcludesGitIgnoredFiles() async throws {
        let root = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("build/\nignored.log\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
        let tracked = root.appendingPathComponent("Sources/App.swift")
        try FileManager.default.createDirectory(
            at: tracked.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("struct App {}\n".utf8).write(to: tracked)
        let untracked = root.appendingPathComponent("Sources/New File.swift")
        try Data("struct NewFile {}\n".utf8).write(to: untracked)
        try Data("ignored\n".utf8).write(to: root.appendingPathComponent("ignored.log"))
        let ignoredBuildFile = root.appendingPathComponent("build/generated.swift")
        try FileManager.default.createDirectory(
            at: ignoredBuildFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("generated\n".utf8).write(to: ignoredBuildFile)
        try runGit(["add", "--", ".gitignore", "Sources/App.swift"], in: root)
        try runGit(["commit", "--quiet", "-m", "Initial"], in: root)

        let nestedFolder = root.appendingPathComponent("Sources", isDirectory: true)
        let index = try await QuickOpenService().index(startingAt: nestedFolder)
        let paths = Set(index.entries.map(\.path))

        XCTAssertEqual(index.root.standardizedFileURL, root.standardizedFileURL)
        XCTAssertTrue(paths.contains("Sources/App.swift"))
        XCTAssertTrue(paths.contains("Sources/New File.swift"))
        XCTAssertTrue(paths.contains("Sources"))
        XCTAssertFalse(paths.contains("ignored.log"))
        XCTAssertFalse(paths.contains("build/generated.swift"))
    }

    func testFuzzyRankingPrefersProjectPathAndRejectsNonSubsequence() throws {
        let entries = [
            QuickOpenEntry(path: "Sources/QuickOpenPanel.swift", isDirectory: false),
            QuickOpenEntry(path: "Sources/QueuedOperation.swift", isDirectory: false),
            QuickOpenEntry(path: "Docs/Readme.md", isDirectory: false)
        ]

        let results = try QuickOpenMatcher.rank(entries, query: "qop")

        XCTAssertEqual(
            results.map(\.path),
            ["Sources/QuickOpenPanel.swift", "Sources/QueuedOperation.swift"]
        )
    }
}
