import XCTest
@testable import RBWM

final class SearchWindowTests: XCTestCase {
    private struct LegacySearchWindow: Codable {
        let root: URL
        let query: String
        let id: UUID
    }

    func testLegacySearchWindowDecodingDefaultsNewOptions() throws {
        let root = URL(fileURLWithPath: "/tmp/legacy-search", isDirectory: true)
        let legacy = LegacySearchWindow(root: root, query: "archive", id: UUID())
        let data = try JSONEncoder().encode(legacy)

        let restored = try JSONDecoder().decode(SearchWindow.self, from: data)

        XCTAssertEqual(restored.root, root)
        XCTAssertEqual(restored.query, "archive")
        XCTAssertEqual(restored.id, legacy.id)
        XCTAssertEqual(restored.scope, .recursive)
        XCTAssertFalse(restored.naturalLanguage)
        XCTAssertFalse(restored.searchContents)
    }

    func testSearchWindowRoundTripsScopeAndSearchOptions() throws {
        let original = SearchWindow(
            root: URL(fileURLWithPath: "/tmp/search-root", isDirectory: true),
            query: "modified last week",
            scope: .global,
            naturalLanguage: true,
            searchContents: true
        )

        let restored = try JSONDecoder().decode(SearchWindow.self, from: JSONEncoder().encode(original))

        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.scope, .global)
        XCTAssertTrue(restored.naturalLanguage)
        XCTAssertTrue(restored.searchContents)
    }
    func testSearchResultLayoutAndSortChoicesAreStable() {
        XCTAssertEqual(SearchResultLayout.allCases, [.list, .grid])
        XCTAssertEqual(SearchResultSort.allCases, [.relevance, .name, .modified, .size])
        XCTAssertEqual(SearchResultLayout(rawValue: "grid"), .grid)
        XCTAssertEqual(SearchResultSort(rawValue: "modified"), .modified)
    }

}
