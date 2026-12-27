import XCTest
@testable import RBWM

final class GitDiffPolicyTests: XCTestCase {
    func testEmptyAndNormalDiffs() {
        XCTAssertEqual(GitDiffPolicy.assess(""), .empty)
        XCTAssertEqual(GitDiffPolicy.assess("diff --git a/a.txt b/a.txt\n+hello\n"), .displayable)
    }

    func testBinaryDiffsAreRejected() {
        XCTAssertEqual(GitDiffPolicy.assess("Binary files a/image.png and b/image.png differ"), .binary)
        XCTAssertEqual(GitDiffPolicy.assess("header\u{0}binary"), .binary)
        XCTAssertEqual(GitDiffPolicy.assess("GIT binary patch\ndata"), .binary)
    }

    func testByteAndLineLimitsAreIndependent() {
        XCTAssertEqual(
            GitDiffPolicy.assess(String(repeating: "x", count: GitDiffPolicy.maximumBytes + 1)),
            .exceedsByteLimit
        )
        XCTAssertEqual(
            GitDiffPolicy.assess(String(repeating: "x\n", count: GitDiffPolicy.maximumLines)),
            .displayable
        )
        XCTAssertEqual(
            GitDiffPolicy.assess(String(repeating: "x\n", count: GitDiffPolicy.maximumLines + 1)),
            .exceedsLineLimit
        )
    }

    func testFallbackNoticeExplainsRejectedPatch() {
        XCTAssertNotNil(GitDiffAssessment.binary.notice)
        XCTAssertNotNil(GitDiffAssessment.exceedsByteLimit.notice)
        XCTAssertNotNil(GitDiffAssessment.exceedsLineLimit.notice)
    }
    func testDiffPresentationAndLayoutChoicesAreStable() {
        XCTAssertEqual(GitDiffPresentation.allCases, [.inline, .window])
        XCTAssertEqual(GitDiffLayout.allCases, [.unified, .sideBySide])
        XCTAssertEqual(GitDiffPresentation(rawValue: "window"), .window)
        XCTAssertEqual(GitDiffLayout(rawValue: "sideBySide"), .sideBySide)
    }

}
