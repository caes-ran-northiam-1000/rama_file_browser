import XCTest
@testable import RBWM

final class GitHubRepositoryServiceTests: XCTestCase {
    func testRepositoryNameIsTrimmedBeforeCreation() {
        let draft = GitHubRepositoryDraft(
            name: "  rama-tools  ",
            summary: "",
            homepage: "",
            hasIssues: true,
            hasWiki: true,
            initializeWithReadme: true
        )

        XCTAssertEqual(draft.normalizedName, "rama-tools")
        XCTAssertNil(draft.validationMessage)
    }

    func testRepositoryNameRejectsSpacesAndPathSeparators() {
        for name in ["two words", "owner/repository", "../escape", ""] {
            let draft = GitHubRepositoryDraft(
                name: name,
                summary: "",
                homepage: "",
                hasIssues: true,
                hasWiki: true,
                initializeWithReadme: true
            )
            XCTAssertNotNil(draft.validationMessage, "Expected \(name) to be rejected.")
        }
    }

    func testRepositoryNameEnforcesGitHubLengthLimit() {
        let draft = GitHubRepositoryDraft(
            name: String(repeating: "r", count: 101),
            summary: "",
            homepage: "",
            hasIssues: true,
            hasWiki: true,
            initializeWithReadme: true
        )

        XCTAssertEqual(
            draft.validationMessage,
            "Repository names must be 100 characters or fewer."
        )
    }
}
