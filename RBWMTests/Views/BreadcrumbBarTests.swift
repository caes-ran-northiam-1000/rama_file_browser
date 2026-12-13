import XCTest
@testable import RBWM

final class BreadcrumbBarTests: XCTestCase {
    func testPathSegmentsIncludeEachAncestorInOrder() {
        let segments = BreadcrumbBar.pathSegments(for: URL(fileURLWithPath: "/tmp/alpha/beta"))

        XCTAssertEqual(segments.map(\.path), ["/", "/tmp", "/tmp/alpha", "/tmp/alpha/beta"])
    }

    func testRootHasOneSegment() {
        XCTAssertEqual(BreadcrumbBar.pathSegments(for: URL(fileURLWithPath: "/")).map(\.path), ["/"])
    }
}
