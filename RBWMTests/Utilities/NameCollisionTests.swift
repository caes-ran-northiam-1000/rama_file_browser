import XCTest
@testable import RBWM

/// uniqueName keeps extensions and counts copies (brief §8.6, §11 M4).
final class NameCollisionTests: XCTestCase {

    func testReturnsNameUnchangedWhenFree() {
        XCTAssertEqual(uniqueName("report.pdf", existing: []), "report.pdf")
    }

    func testFirstCollisionAddsCopy() {
        XCTAssertEqual(uniqueName("report.pdf", existing: ["report.pdf"]), "report copy.pdf")
    }

    func testSecondCollisionAddsCopyTwo() {
        let existing: Set<String> = ["report.pdf", "report copy.pdf"]
        XCTAssertEqual(uniqueName("report.pdf", existing: existing), "report copy 2.pdf")
    }

    func testNameWithoutExtension() {
        XCTAssertEqual(uniqueName("Makefile", existing: ["Makefile"]), "Makefile copy")
    }

    func testDotfileKeepsItsNameAsBase() {
        XCTAssertEqual(uniqueName(".gitignore", existing: [".gitignore"]), ".gitignore copy")
    }

    func testMultipleDotsKeepOnlyLastExtension() {
        XCTAssertEqual(uniqueName("archive.tar.gz", existing: ["archive.tar.gz"]), "archive.tar copy.gz")
    }

    func testSkipsGapsAlreadyTaken() {
        let existing: Set<String> = ["a.txt", "a copy.txt", "a copy 2.txt", "a copy 3.txt"]
        XCTAssertEqual(uniqueName("a.txt", existing: existing), "a copy 4.txt")
    }
}
