import XCTest
@testable import RBWM

/// FilterSet data and the real filter pipeline.
final class FilterSetTests: XCTestCase {
    func testDefaultFilterSetIsEmpty() {
        XCTAssertTrue(FilterSet().isEmpty)
    }

    func testAnyTypeFilterMakesSetNonEmpty() {
        var filters = FilterSet()
        filters.types.insert(.images)
        XCTAssertFalse(filters.isEmpty)
    }

    func testEachFilterKindCountsAsActive() {
        var tagged = FilterSet(); tagged.tags = [.mars]
        var git = FilterSet(); git.git = [.modified]
        var comments = FilterSet(); comments.comments = .hasComments
        XCTAssertFalse(tagged.isEmpty)
        XCTAssertEqual(git.isEmpty, !FeatureFlags.gitEnabled)
        XCTAssertFalse(comments.isEmpty)
    }

    func testSizeFilterKeepsOnlyMatchingFiles() {
        let small = PreviewFixtures.makeItem(name: "small.txt", size: 512)
        let large = PreviewFixtures.makeItem(name: "large.zip", size: 200_000_000)
        let folder = PreviewFixtures.makeItem(name: "folder", isDirectory: true)
        var filters = FilterSet()
        filters.size = .small
        let result = FilterSetFiltering.apply([small, large, folder], filters: filters)
        XCTAssertEqual(result.map(\.name), ["small.txt"])
    }

    func testCommittedGitFilterKeepsFilesInOutgoingLocalCommits() {
        let root = PreviewFixtures.folderURL
        let committed = PreviewFixtures.makeItem(name: "committed.txt", size: 10)
        let modified = PreviewFixtures.makeItem(name: "modified.txt", size: 10)
        let untracked = PreviewFixtures.makeItem(name: "untracked.txt", size: 10)
        let status = GitStatus(
            root: root,
            repoName: "repo",
            branch: "main",
            shortHead: "abc12345",
            upstream: "origin/main",
            ahead: 0,
            behind: 0,
            entries: [
                GitEntry(path: "modified.txt", index: nil, worktree: .modified,
                         isUntracked: false, isConflicted: false, isUnpushed: false, modifiedDate: nil),
                GitEntry(path: "untracked.txt", index: nil, worktree: .added,
                         isUntracked: true, isConflicted: false, isUnpushed: false, modifiedDate: nil)
            ],
            unpushedPaths: ["committed.txt"]
        )
        var filters = FilterSet()
        filters.git = [.committed]

        let result = FilterSetFiltering.apply([committed, modified, untracked], filters: filters, gitStatus: status)
        XCTAssertEqual(
            result.map(\.name),
            FeatureFlags.gitEnabled ? ["committed.txt"] : ["committed.txt", "modified.txt", "untracked.txt"]
        )
    }

    func testSavedGitFilterDoesNotHideItemsWhileGitIsDisabled() {
        let item = PreviewFixtures.makeItem(name: "file.txt", size: 10)
        var filters = FilterSet()
        filters.git = [.modified]

        XCTAssertEqual(
            FilterSetFiltering.apply([item], filters: filters).map(\.name),
            FeatureFlags.gitEnabled ? [] : ["file.txt"]
        )
    }

    func testDateFilterUsesCalendarDay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let item = PreviewFixtures.makeItem(name: "today", size: 10, modified: now)
        var filters = FilterSet()
        filters.date = .today
        XCTAssertEqual(FilterSetFiltering.apply([item], filters: filters, now: now).count, 1)
    }
}
