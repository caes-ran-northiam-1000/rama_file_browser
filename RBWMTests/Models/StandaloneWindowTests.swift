import XCTest
@testable import RBWM

final class StandaloneWindowTests: XCTestCase {
    func testPinMeWindowRoundTripsItsStableIdentity() throws {
        let original = PinMeWindow()
        let data = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(PinMeWindow.self, from: data)
        XCTAssertEqual(restored, original)
    }

    func testGitDiffWindowRoundTripsItsEntryAndRepository() throws {
        let timestamp = Date(timeIntervalSince1970: 1_766_000_000)
        let entry = GitEntry(
            path: "Sources/Browser.swift",
            index: .modified,
            worktree: .added,
            isUntracked: false,
            isConflicted: false,
            isUnpushed: true,
            modifiedDate: timestamp
        )
        let original = GitDiffWindow(
            entry: entry,
            root: URL(fileURLWithPath: "/tmp/repository", isDirectory: true)
        )

        let data = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(GitDiffWindow.self, from: data)

        XCTAssertEqual(restored.id, original.id)
        XCTAssertEqual(restored.entry, entry)
        XCTAssertEqual(restored.root, original.root)
    }
}
