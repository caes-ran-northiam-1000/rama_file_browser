import XCTest
@testable import RBWM

final class SearchHistoryStoreTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-search-history-initial", isDirectory: true)
    private var store: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-search-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func entry(
        _ query: String,
        scope: SearchScope = .recursive,
        root: URL? = nil,
        naturalLanguage: Bool = false,
        searchContents: Bool = false
    ) -> SearchHistoryEntry {
        SearchHistoryEntry(
            query: query,
            root: root ?? directory,
            scope: scope,
            naturalLanguage: naturalLanguage,
            searchContents: searchContents
        )
    }

    func testRecordingTheSameRequestMovesItToTheFrontWithoutDuplicating() async throws {
        let history = SearchHistoryStore(store: store)
        try await history.record(entry(" invoices "))
        try await history.record(entry("projects"))
        try await history.record(entry("INVOICES"))

        let entries = await history.entries
        XCTAssertEqual(entries.map(\.query), ["INVOICES", "projects"])
    }

    func testRootScopeAndContentOptionsDistinguishRequests() async throws {
        let history = SearchHistoryStore(store: store)
        let otherRoot = directory.appendingPathComponent("other", isDirectory: true)
        try await history.record(entry("report", scope: .recursive))
        try await history.record(entry("report", scope: .currentFolder))
        try await history.record(entry("report", root: otherRoot))
        try await history.record(entry("report", searchContents: true))

        let entries = await history.entries
        XCTAssertEqual(entries.count, 4)
    }

    func testHistoryIsBoundedToTheNewestThirtyEntries() async throws {
        let history = SearchHistoryStore(store: store)
        for index in 0..<(SearchHistoryStore.limit + 5) {
            try await history.record(entry("query \(index)"))
        }

        let entries = await history.entries
        XCTAssertEqual(entries.count, SearchHistoryStore.limit)
        XCTAssertEqual(entries.first?.query, "query \(SearchHistoryStore.limit + 4)")
    }

    func testHistoryPersistsAcrossStoreInstances() async throws {
        let first = SearchHistoryStore(store: store)
        try await first.record(entry("project status", scope: .global, naturalLanguage: true))

        let restored = SearchHistoryStore(store: store)
        try await restored.load()
        let entries = await restored.entries

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.query, "project status")
        XCTAssertEqual(entries.first?.scope, .global)
        XCTAssertTrue(entries.first?.naturalLanguage == true)
    }

    func testClearRemovesPersistedHistory() async throws {
        let history = SearchHistoryStore(store: store)
        try await history.record(entry("temporary query"))
        try await history.clear()

        let restored = SearchHistoryStore(store: store)
        try await restored.load()
        let entries = await restored.entries
        XCTAssertTrue(entries.isEmpty)
    }

    func testBlankQueriesAreNotStored() async throws {
        let history = SearchHistoryStore(store: store)
        try await history.record(entry("   "))
        let entries = await history.entries
        XCTAssertTrue(entries.isEmpty)
    }
}
