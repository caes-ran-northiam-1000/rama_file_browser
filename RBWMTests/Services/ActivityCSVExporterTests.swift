import XCTest
@testable import RBWM

final class ActivityCSVExporterTests: XCTestCase {
    func testCSVQuotesCommasQuotesAndEmbeddedNewlines() {
        let entry = ActivityEntry(
            kind: .rename,
            text: "A \"quoted\", action\ncontinued",
            location: "/tmp/Folder, With Commas",
            details: "line one\nline two"
        )

        let csv = ActivityCSVExporter.csv(for: [entry])

        XCTAssertTrue(csv.hasPrefix("\"Date\",\"Type\",\"Action\",\"Location\",\"Details\"\r\n"))
        XCTAssertTrue(csv.contains("\"A \"\"quoted\"\", action\ncontinued\""))
        XCTAssertTrue(csv.contains("\"/tmp/Folder, With Commas\""))
        XCTAssertTrue(csv.contains("\"line one\nline two\""))
        XCTAssertTrue(csv.hasSuffix("\r\n"))
    }

    func testFormulaLikeValuesAreNeutralizedInEveryUserControlledColumn() {
        let entry = ActivityEntry(
            kind: .open,
            text: "=HYPERLINK(\"https://example.invalid\",\"open\")",
            location: "  +SUM(1,2)",
            details: "\t@malicious"
        )

        let csv = ActivityCSVExporter.csv(for: [entry])

        XCTAssertTrue(csv.contains("\"'=HYPERLINK"))
        XCTAssertTrue(csv.contains("\"'  +SUM"))
        XCTAssertTrue(csv.contains("\"'\t@malicious\""))
    }

    func testOrdinaryValuesRemainUnchanged() {
        XCTAssertEqual(ActivityCSVExporter.csvField("plain text"), "\"plain text\"")
        XCTAssertEqual(ActivityCSVExporter.csvField("42 items"), "\"42 items\"")
    }
}
