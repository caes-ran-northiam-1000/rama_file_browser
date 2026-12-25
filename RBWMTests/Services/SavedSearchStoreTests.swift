import XCTest
@testable import RBWM

final class SavedSearchStoreTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-smart-folders-initial", isDirectory: true)
    private var persistence: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-smart-folders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    func testSaveLoadAndDeleteSmartFolder() async throws {
        let store = SavedSearchStore(store: persistence)
        let query = SearchQuery(text: "research", scope: .recursive, root: directory, naturalLanguage: false)
        let saved = try await store.save(name: "Research", query: query, filters: FilterSet())
        XCTAssertEqual(saved.name, "Research")

        let restored = SavedSearchStore(store: persistence)
        try await restored.load()
        let entries = await restored.searches
        XCTAssertEqual(entries.map(\.name), ["Research"])
        XCTAssertEqual(entries.first?.query, query)

        try await restored.delete(id: saved.id)
        let remaining = await restored.searches
        XCTAssertTrue(remaining.isEmpty)
    }

    func testSavingSameNameUpdatesRatherThanDuplicates() async throws {
        let store = SavedSearchStore(store: persistence)
        let first = SearchQuery(text: "alpha", scope: .recursive, root: directory, naturalLanguage: false)
        let second = SearchQuery(text: "beta", scope: .recursive, root: directory, naturalLanguage: false)
        let original = try await store.save(name: "My Search", query: first, filters: FilterSet())
        let updated = try await store.save(name: "my search", query: second, filters: FilterSet())
        let entries = await store.searches
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.query.text, "beta")
    }

    func testSavedSearchPersistsOptInContentSearchMode() async throws {
        let store = SavedSearchStore(store: persistence)
        let query = SearchQuery(
            text: "migration",
            scope: .recursive,
            root: directory,
            naturalLanguage: false,
            searchContents: true
        )
        let saved = try await store.save(name: "Migration Notes", query: query, filters: FilterSet())

        let restored = SavedSearchStore(store: persistence)
        try await restored.load()
        let restoredSearch = await restored.searches.first { $0.id == saved.id }

        XCTAssertEqual(restoredSearch?.query, query)
        XCTAssertTrue(restoredSearch?.query.searchContents == true)
    }

    func testSavedSearchPersistsOptInContentSearchMode() async throws {
        let store = SavedSearchStore(store: persistence)
        let query = SearchQuery(
            text: "migration",
            scope: .recursive,
            root: directory,
            naturalLanguage: false,
            searchContents: true
        )
        let saved = try await store.save(name: "Migration Notes", query: query, filters: FilterSet())

        let restored = SavedSearchStore(store: persistence)
        try await restored.load()
        let restoredEntries = await restored.searches
        let restoredSearch = restoredEntries.first { $0.id == saved.id }

        XCTAssertEqual(restoredSearch?.query, query)
        XCTAssertTrue(restoredSearch?.query.searchContents == true)
    }

    func testSmartFolderLocationCodableRoundTrip() throws {
        let query = SearchQuery(text: "architecture", scope: .recursive, root: directory, naturalLanguage: false)
        let saved = SavedSearch(name: "Architecture", query: query, filters: FilterSet())
        let data = try JSONEncoder().encode(Location.smartFolder(saved))
        let restored = try JSONDecoder().decode(Location.self, from: data)
        XCTAssertEqual(restored, .smartFolder(saved))
    }

    func testBlankNameIsRejected() async throws {
        let store = SavedSearchStore(store: persistence)
        let query = SearchQuery(text: "x", scope: .recursive, root: directory, naturalLanguage: false)
        do {
            _ = try await store.save(name: "  ", query: query, filters: FilterSet())
            XCTFail("A blank Smart Folder name must be rejected.")
        } catch {
            XCTAssertEqual(error as? SavedSearchStoreError, .emptyName)
        }
    }
}
