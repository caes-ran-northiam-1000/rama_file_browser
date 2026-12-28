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

    func testRepositoryDescriptionEnforcesGitHubLengthLimit() {
        let draft = GitHubRepositoryDraft(
            name: "rama-tools",
            summary: String(repeating: "d", count: 351),
            homepage: "",
            hasIssues: true,
            hasWiki: true,
            initializeWithReadme: true
        )

        XCTAssertEqual(
            draft.validationMessage,
            "Repository descriptions must be 350 characters or fewer."
        )
    }

    func testHomepageRequiresCompleteHTTPURL() {
        for homepage in ["www.example.com", "ftp://example.com", "https://"] {
            let draft = GitHubRepositoryDraft(
                name: "rama-tools",
                summary: "",
                homepage: homepage,
                hasIssues: true,
                hasWiki: true,
                initializeWithReadme: true
            )
            XCTAssertNotNil(draft.validationMessage, "Expected \(homepage) to be rejected.")
        }
    }

    func testHomepageAcceptsHTTPSAndTrimsWhitespace() {
        let draft = GitHubRepositoryDraft(
            name: "rama-tools",
            summary: "  Rama tools  ",
            homepage: "  https://example.com/rama  ",
            hasIssues: true,
            hasWiki: true,
            initializeWithReadme: true
        )

        XCTAssertNil(draft.validationMessage)
        XCTAssertEqual(draft.normalizedSummary, "Rama tools")
        XCTAssertEqual(draft.normalizedHomepage, "https://example.com/rama")
    }

    func testUpdatePayloadEncodesClearedFieldsAsExplicitNull() throws {
        let payload = GitHubRepositoryUpdatePayload(
            description: nil,
            homepage: nil,
            hasIssues: true,
            hasWiki: false
        )

        let data = try JSONEncoder().encode(payload)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(object["description"] is NSNull)
        XCTAssertTrue(object["homepage"] is NSNull)
        XCTAssertEqual(object["has_issues"] as? Bool, true)
        XCTAssertEqual(object["has_wiki"] as? Bool, false)
    }
}
