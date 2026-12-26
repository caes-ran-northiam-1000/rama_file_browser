import XCTest

@testable import RBWM

final class GitDiffAndHistoryTests: XCTestCase {
  private func makeRepository() throws -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("rbwm-git-diff-history-\(UUID().uuidString)", isDirectory: true)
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
        domain: "GitDiffAndHistoryTests",
        code: Int(process.terminationStatus),
        userInfo: [NSLocalizedDescriptionKey: "Git command failed: \(arguments.first ?? "")"]
      )
    }
  }

  func testUnstagedDiffIncludesTrackedAndUntrackedFileChanges() async throws {
    let root = try makeRepository()
    defer { try? FileManager.default.removeItem(at: root) }
    let tracked = root.appendingPathComponent("tracked file.txt")
    try Data("base\n".utf8).write(to: tracked)
    try runGit(["add", "--", "tracked file.txt"], in: root)
    try runGit(["commit", "--quiet", "-m", "Initial"], in: root)
    try Data("working copy\n".utf8).write(to: tracked)
    try Data("untracked contents\n".utf8).write(to: root.appendingPathComponent("new file.txt"))

    let service = GitService()
    let fetchedStatus = try await service.status(for: root)
    let status = try XCTUnwrap(fetchedStatus)
    let trackedEntry = try XCTUnwrap(status.entries.first { $0.path == "tracked file.txt" })
    let untrackedEntry = try XCTUnwrap(status.entries.first { $0.path == "new file.txt" })

    let trackedDiff = try await service.unstagedDiff(for: trackedEntry, in: root)
    let untrackedDiff = try await service.unstagedDiff(for: untrackedEntry, in: root)

    XCTAssertTrue(trackedDiff.contains("+working copy"))
    XCTAssertTrue(untrackedDiff.contains("+untracked contents"))
  }

  func testCommitHistoryLoadsMetadataAndDetailsForSelectedCommit() async throws {
    let root = try makeRepository()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("history.txt")
    try Data("first\n".utf8).write(to: file)
    try runGit(["add", "--", "history.txt"], in: root)
    try runGit(["commit", "--quiet", "-m", "First change", "-m", "Commit body"], in: root)
    try Data("second\n".utf8).write(to: file)
    try runGit(["add", "--", "history.txt"], in: root)
    try runGit(["commit", "--quiet", "-m", "Second change"], in: root)

    let service = GitService()
    let commits = try await service.commitHistory(in: root)
    let latest = try XCTUnwrap(commits.first)
    let details = try await service.commitDetails(latest, in: root)

    XCTAssertEqual(commits.count, 2)
    XCTAssertEqual(latest.subject, "Second change")
    XCTAssertEqual(latest.authorName, "RBWM Test")
    XCTAssertEqual(
      commits.last?.body.trimmingCharacters(in: .whitespacesAndNewlines), "Commit body")
    XCTAssertTrue(details.contains("Second change"))
    XCTAssertTrue(details.contains("+second"))
  }

  func testCommitHistorySupportsLoadingSubsequentPages() async throws {
    let root = try makeRepository()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("history.txt")
    for subject in ["First", "Second", "Third"] {
      try Data("\(subject)\n".utf8).write(to: file)
      try runGit(["add", "--", "history.txt"], in: root)
      try runGit(["commit", "--quiet", "-m", subject], in: root)
    }

    let service = GitService()
    let firstPage = try await service.commitHistory(in: root, limit: 2)
    let secondPage = try await service.commitHistory(in: root, limit: 2, skip: firstPage.count)

    XCTAssertEqual(firstPage.map(\.subject), ["Third", "Second"])
    XCTAssertEqual(secondPage.map(\.subject), ["First"])
  }
}
