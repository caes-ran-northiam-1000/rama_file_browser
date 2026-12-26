import XCTest
@testable import RBWM

/// FilterSet data and the real filter pipeline. Feature-dependent behavior is tested with the flags passed
/// explicitly, so both states run on every test pass.
final class FilterSetTests: XCTestCase {
    func testDefaultFilterSetIsEmpty() {
        XCTAssertTrue(FilterSet().isEmpty)
    }

    func testAnyTypeFilterMakesSetNonEmpty() {
        var filters = FilterSet()
        filters.types.insert(.images)
        XCTAssertFalse(filters.isEmpty)
    }

    func testCommentFiltersAreActiveOnlyWhileEnabled() {
        var comments = FilterSet(); comments.comments = .hasComments
        XCTAssertFalse(comments.hasNoActiveFilters(gitEnabled: true, commentsEnabled: true))
    }

    func testLegacyTagFiltersAreIgnoredWhenRestoringSavedFilters() throws {
        let data = Data(#"{"types":[],"date":null,"size":null,"tags":["mars"],"git":[],"comments":null}"#.utf8)
        let filters = try JSONDecoder().decode(FilterSet.self, from: data)
        XCTAssertTrue(filters.hasNoActiveFilters(gitEnabled: false, commentsEnabled: false))
    }

    func testLegacyTagSortKeyRestoresAsName() throws {
        let key = try JSONDecoder().decode(SortKey.self, from: Data(#""tags""#.utf8))
        XCTAssertEqual(key, .name)
    }

    func testGitFilterCountsOnlyWhileGitIsEnabled() {
        var git = FilterSet(); git.git = [.modified]
        XCTAssertFalse(git.hasNoActiveFilters(gitEnabled: true, commentsEnabled: true))
        XCTAssertTrue(git.hasNoActiveFilters(gitEnabled: false, commentsEnabled: true))
    }

    func testCommentFilterCountsOnlyWhileCommentsAreEnabled() {
        var comments = FilterSet(); comments.comments = .noComments
        XCTAssertFalse(comments.hasNoActiveFilters(gitEnabled: false, commentsEnabled: true))
        XCTAssertTrue(comments.hasNoActiveFilters(gitEnabled: false, commentsEnabled: false))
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

    func testCommittedGitFilterKeepsFilesInOutgoingLocalCommitsWhenEnabled() {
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
        let items = [committed, modified, untracked]

        let enabled = FilterSetFiltering.apply(items, filters: filters, gitStatus: status, gitEnabled: true)
        XCTAssertEqual(enabled.map(\.name), ["committed.txt"])

        let disabled = FilterSetFiltering.apply(items, filters: filters, gitStatus: status, gitEnabled: false)
        XCTAssertEqual(disabled.map(\.name), ["committed.txt", "modified.txt", "untracked.txt"])
    }

    func testGitFilterWithoutStatusHidesItemsWhenEnabledAndIgnoresThemWhenDisabled() {
        let item = PreviewFixtures.makeItem(name: "file.txt", size: 10)
        var filters = FilterSet()
        filters.git = [.modified]

        XCTAssertEqual(FilterSetFiltering.apply([item], filters: filters, gitEnabled: true).map(\.name), [])
        XCTAssertEqual(FilterSetFiltering.apply([item], filters: filters, gitEnabled: false).map(\.name), ["file.txt"])
    }

    func testCommentFilterIsIgnoredWhileCommentsAreDisabled() {
        let commented = PreviewFixtures.makeItem(name: "a.txt", size: 10)
        let plain = PreviewFixtures.makeItem(name: "b.txt", size: 10)
        var filters = FilterSet()
        filters.comments = .hasComments
        let names: Set<String> = ["a.txt"]

        XCTAssertEqual(
            FilterSetFiltering.apply([commented, plain], filters: filters, commentedNames: names, commentsEnabled: true).map(\.name),
            ["a.txt"]
        )
        XCTAssertEqual(
            FilterSetFiltering.apply([commented, plain], filters: filters, commentedNames: names, commentsEnabled: false).map(\.name),
            ["a.txt", "b.txt"]
        )
    }

    func testFinderTagFiltersMatchAnySelectedTag() {
        let red = PreviewFixtures.makeItem(name: "red.txt", size: 10, finderTags: ["Red"])
        let blue = PreviewFixtures.makeItem(name: "blue.txt", size: 10, finderTags: ["Blue"])
        let untagged = PreviewFixtures.makeItem(name: "plain.txt", size: 10)
        var filters = FilterSet()
        filters.finderTags = ["Red", "Blue"]
        let result = FilterSetFiltering.apply([red, blue, untagged], filters: filters)
        XCTAssertEqual(Set(result.map(\.name)), Set(["red.txt", "blue.txt"]))
    }

    func testFinderTagFilterCountsAsAnActiveFilter() {
        var filters = FilterSet()
        filters.finderTags = ["Red"]
        XCTAssertFalse(filters.isEmpty)
        filters.finderTags = []
        XCTAssertTrue(filters.isEmpty)
    }

    func testDateFilterUsesCalendarDay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let item = PreviewFixtures.makeItem(name: "today", size: 10, modified: now)
        var filters = FilterSet()
        filters.date = .today
        XCTAssertEqual(FilterSetFiltering.apply([item], filters: filters, now: now).count, 1)
    }
}
