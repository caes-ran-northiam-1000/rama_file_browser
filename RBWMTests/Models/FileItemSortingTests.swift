import XCTest
@testable import RBWM

/// Sorting tests against FileSort, the real sort code (brief §8.1, design part 9).
final class FileItemSortingTests: XCTestCase {

    private func file(_ name: String, size: Int64 = 1, modified: Date? = nil) -> FileItem {
        PreviewFixtures.makeItem(name: name, size: size, modified: modified)
    }

    private func folder(_ name: String) -> FileItem {
        PreviewFixtures.makeItem(name: name, isDirectory: true)
    }

    func testNumericNamesSortNaturally() {
        let sorted = FileSort.sorted([file("file10.txt"), file("file2.txt"), file("File1.txt")],
                                     by: .name, ascending: true)
        XCTAssertEqual(sorted.map(\.name), ["File1.txt", "file2.txt", "file10.txt"])
    }

    func testFoldersAlwaysSortBeforeFiles() {
        let sorted = FileSort.sorted([file("a.txt"), folder("zeta")], by: .name, ascending: true)
        XCTAssertEqual(sorted.map(\.name), ["zeta", "a.txt"])
    }

    func testFoldersStayFirstWhenDescending() {
        let sorted = FileSort.sorted([folder("alpha"), file("zebra.txt")], by: .name, ascending: false)
        XCTAssertEqual(sorted.map(\.name), ["alpha", "zebra.txt"])
    }

    func testSizeSortAscendingAndDescending() {
        let items = [file("small", size: 10), file("big", size: 900), file("mid", size: 100)]
        XCTAssertEqual(FileSort.sorted(items, by: .size, ascending: true).map(\.name), ["small", "mid", "big"])
        XCTAssertEqual(FileSort.sorted(items, by: .size, ascending: false).map(\.name), ["big", "mid", "small"])
    }

    func testDateSortUsesModifiedDate() {
        let old = file("old", modified: Date(timeIntervalSince1970: 1_000))
        let new = file("new", modified: Date(timeIntervalSince1970: 2_000))
        XCTAssertEqual(FileSort.sorted([new, old], by: .dateModified, ascending: true).map(\.name), ["old", "new"])
    }

    func testGitStatusSortPrioritizesConflictsChangesNewAndCleanFiles() {
        let root = PreviewFixtures.folderURL
        let conflict = file("conflict.txt")
        let modified = file("modified.txt")
        let untracked = file("untracked.txt")
        let clean = file("clean.txt")
        let status = GitStatus(
            root: root,
            repoName: "repo",
            branch: "main",
            shortHead: "abc12345",
            upstream: nil,
            ahead: 0,
            behind: 0,
            entries: [
                GitEntry(path: "conflict.txt", index: nil, worktree: nil,
                         isUntracked: false, isConflicted: true, isUnpushed: false, modifiedDate: nil),
                GitEntry(path: "modified.txt", index: nil, worktree: .modified,
                         isUntracked: false, isConflicted: false, isUnpushed: false, modifiedDate: nil),
                GitEntry(path: "untracked.txt", index: nil, worktree: .added,
                         isUntracked: true, isConflicted: false, isUnpushed: false, modifiedDate: nil)
            ]
        )

        let sorted = FileSort.sorted([clean, untracked, modified, conflict], by: .gitStatus, ascending: true, gitStatus: status)
        XCTAssertEqual(sorted.map(\.name), ["conflict.txt", "modified.txt", "untracked.txt", "clean.txt"])
    }

    func testUnpushedCommittedFilesSortAfterWorkingTreeChanges() {
        let root = PreviewFixtures.folderURL
        let modified = file("modified.txt")
        let committed = file("committed.txt")
        let clean = file("clean.txt")
        let status = GitService.parseStatus(
            "1 .M N... 100644 100644 100644 aaa bbb modified.txt\n",
            root: root,
            unpushedPaths: ["committed.txt"]
        )
        let sorted = FileSort.sorted([clean, committed, modified], by: .gitStatus, ascending: true, gitStatus: status)
        XCTAssertEqual(sorted.map(\.name), ["modified.txt", "committed.txt", "clean.txt"])
    }

    func testIncrementalMergeMatchesFullSortForEverySortDirection() {
        let initial = [
            folder("folder-z"),
            file("file10.txt", size: 10, modified: Date(timeIntervalSince1970: 2_000)),
            file("file2.txt", size: 2, modified: Date(timeIntervalSince1970: 1_000))
        ]
        let additions = [
            file("file20.txt", size: 20, modified: Date(timeIntervalSince1970: 3_000)),
            folder("folder-a"),
            file("file1.txt", size: 1, modified: Date(timeIntervalSince1970: 500))
        ]
        let status = GitService.parseStatus(
            "1 .M N... 100644 100644 100644 aaa bbb file10.txt\n? file20.txt\n",
            root: PreviewFixtures.folderURL,
            unpushedPaths: ["file2.txt"]
        )

        for key in SortKey.allCases {
            for ascending in [true, false] {
                let existingSorted = FileSort.sorted(
                    initial, by: key, ascending: ascending, gitStatus: status
                )
                let merged = FileSort.merging(
                    existingSorted,
                    with: additions,
                    by: key,
                    ascending: ascending,
                    gitStatus: status
                )
                let expected = FileSort.sorted(
                    initial + additions, by: key, ascending: ascending, gitStatus: status
                )
                XCTAssertEqual(
                    merged.map(\.url),
                    expected.map(\.url),
                    "Incremental merge differed for \(key), ascending=\(ascending)."
                )
            }
        }
    }

}
