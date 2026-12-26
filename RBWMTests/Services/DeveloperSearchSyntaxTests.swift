import XCTest
@testable import RBWM

final class DeveloperSearchSyntaxTests: XCTestCase {
    func testPlainTextRemainsAndMatched() throws {
        let query = try DeveloperSearchQuery.parse("monthly report")
        XCTAssertEqual(query.textTerms, ["monthly", "report"])
        XCTAssertTrue(query.matchesText("Monthly finance report"))
        XCTAssertFalse(query.matchesText("Monthly finance summary"))
        XCTAssertFalse(query.hasOperators)
    }

    func testExtensionAndPathGlobs() throws {
        let query = try DeveloperSearchQuery.parse(#"invoice ext:pdf,md path:Clients/**/*.pdf"#)
        XCTAssertEqual(query.textTerms, ["invoice"])
        XCTAssertTrue(query.matchesText("Invoice April"))
        XCTAssertTrue(query.matchesPath("Clients/Acme/April/invoice.pdf", fileExtension: "pdf"))
        XCTAssertFalse(query.matchesPath("Clients/Acme/April/invoice.txt", fileExtension: "txt"))
        XCTAssertFalse(query.matchesPath("Archive/invoice.pdf", fileExtension: "pdf"))
    }

    func testExclusionsApplyAfterPositiveFilters() throws {
        let query = try DeveloperSearchQuery.parse("ext:swift -ext:generated -path:**/Build/**")
        XCTAssertTrue(query.matchesPath("Sources/App.swift", fileExtension: "swift"))
        XCTAssertFalse(query.matchesPath("Sources/App.generated", fileExtension: "generated"))
        XCTAssertFalse(query.matchesPath("Build/App.swift", fileExtension: "swift"))
    }

    func testQuotedAndEscapedSpaces() throws {
        let quoted = try DeveloperSearchQuery.parse(#"path:"Client Files/**/*.md" ext:md"#)
        XCTAssertTrue(quoted.matchesPath("Client Files/Notes/readme.md", fileExtension: "md"))
        let escaped = try DeveloperSearchQuery.parse(#"path:Client\ Files/**/*.md"#)
        XCTAssertTrue(escaped.matchesPath("Client Files/Notes/readme.md", fileExtension: "md"))
    }

    func testMalformedSyntaxIsRejected() {
        XCTAssertThrowsError(try DeveloperSearchQuery.parse("ext:"))
        XCTAssertThrowsError(try DeveloperSearchQuery.parse(#"path:"unfinished"#))
        XCTAssertThrowsError(try DeveloperSearchQuery.parse("regex:.*swift"))
        XCTAssertThrowsError(try DeveloperSearchQuery.parse("invoice\\"))
    }

    func testFilterOnlyQueryWorksWithoutTextTerms() throws {
        let query = try DeveloperSearchQuery.parse("ext:swift")
        XCTAssertTrue(query.isEmpty == false)
        XCTAssertTrue(query.matchesText("anything"))
        XCTAssertTrue(query.matchesPath("Sources/App.swift", fileExtension: "swift"))
        XCTAssertFalse(query.matchesPath("Sources/App.py", fileExtension: "py"))
    }
}
