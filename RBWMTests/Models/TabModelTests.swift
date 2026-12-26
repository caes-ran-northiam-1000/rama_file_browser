import XCTest
@testable import RBWM

/// Tab history and goUp rules (brief §11 M1, §1.2).
@MainActor
final class TabModelTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/test")
    private let docs = URL(fileURLWithPath: "/Users/test/Documents")

    private func makeTab() -> TabModel {
        TabModel(location: .folder(home), viewMode: .grid)
    }

    func testNavigatePushesBackStack() {
        let tab = makeTab()
        tab.navigate(to: .folder(docs))
        XCTAssertEqual(tab.location, .folder(docs))
        XCTAssertEqual(tab.backStack, [.folder(home)])
    }

    func testGoBackRestoresPreviousLocation() {
        let tab = makeTab()
        tab.navigate(to: .folder(docs))
        tab.goBack()
        XCTAssertEqual(tab.location, .folder(home))
        XCTAssertEqual(tab.forwardStack, [.folder(docs)])
    }

    func testGoForwardRestoresLocation() {
        let tab = makeTab()
        tab.navigate(to: .folder(docs))
        tab.goBack()
        tab.goForward()
        XCTAssertEqual(tab.location, .folder(docs))
    }

    func testNavigatingClearsForwardStack() {
        let tab = makeTab()
        tab.navigate(to: .folder(docs))
        tab.goBack()
        tab.navigate(to: .recents)
        XCTAssertTrue(tab.forwardStack.isEmpty)
    }

    func testNavigatingToSameLocationAddsNoHistory() {
        let tab = makeTab()
        tab.navigate(to: .folder(home))
        XCTAssertTrue(tab.backStack.isEmpty)
    }

    func testGoUpMovesToParentFolder() {
        let tab = TabModel(location: .folder(docs), viewMode: .grid)
        tab.goUp()
        guard case .folder(let location) = tab.location else {
            XCTFail("Going up from a folder should stay in a folder location.")
            return
        }
        XCTAssertEqual(location.standardizedFileURL.path, home.standardizedFileURL.path)
    }

    func testGoUpIsNoOpOnVirtualLocation() {
        let tab = TabModel(location: .recents, viewMode: .grid)
        tab.goUp()
        XCTAssertEqual(tab.location, .recents)
        XCTAssertTrue(tab.backStack.isEmpty)
    }

    func testGoUpIsNoOpAtRoot() {
        let tab = TabModel(location: .folder(URL(fileURLWithPath: "/")), viewMode: .grid)
        tab.goUp()
        XCTAssertEqual(tab.location, .folder(URL(fileURLWithPath: "/")))
        XCTAssertTrue(tab.backStack.isEmpty)
    }

    func testBackAtStartDoesNothing() {
        let tab = makeTab()
        tab.goBack()
        XCTAssertEqual(tab.location, .folder(home))
    }

    func testNavigatingToSearchLocationRecordsHistory() {
        let tab = makeTab()
        let query = SearchQuery(text: "readme", scope: .recursive, root: home, naturalLanguage: false)
        tab.navigate(to: .search(query))
        XCTAssertEqual(tab.location, .search(query))
        XCTAssertEqual(tab.backStack, [.folder(home)])
    }

    func testUpdatingSearchDoesNotAddHistory() {
        let tab = makeTab()
        let first = SearchQuery(text: "readme", scope: .recursive, root: home, naturalLanguage: false)
        let updated = SearchQuery(text: "report", scope: .global, root: nil, naturalLanguage: false)
        tab.navigate(to: .search(first))
        tab.updateSearch(updated)
        XCTAssertEqual(tab.location, .search(updated))
        XCTAssertEqual(tab.backStack, [.folder(home)])
    }

    func testGoUpIsNoOpOnSearchLocation() {
        let query = SearchQuery(text: "x", scope: .currentFolder, root: home, naturalLanguage: false)
        let tab = TabModel(location: .search(query), viewMode: .grid)
        tab.goUp()
        XCTAssertEqual(tab.location, .search(query))
    }

    func testAppendingItemsTracksBatchRangeAndReplacementClearsIt() {
        let tab = makeTab()
        let first = PreviewFixtures.makeItem(name: "first.txt")
        let second = PreviewFixtures.makeItem(name: "second.txt")

        tab.appendItems([first])
        XCTAssertEqual(tab.appendedItemRange, 0..<1)
        XCTAssertEqual(tab.contentRevision, 1)

        tab.appendItems([second])
        XCTAssertEqual(tab.appendedItemRange, 1..<2)
        XCTAssertEqual(tab.contentRevision, 2)
        XCTAssertEqual(tab.items.map(\.name), ["first.txt", "second.txt"])

        tab.items = [first, second]
        XCTAssertNil(tab.appendedItemRange)
        XCTAssertEqual(tab.contentRevision, 3)
    }

}

@MainActor
final class WindowModelSessionTests: XCTestCase {
    func testWindowSessionsRemainIndependentAndPreserveTabIDs() {
        let firstID = "test-\(UUID().uuidString)"
        let secondID = "test-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer {
            defaults.removeObject(forKey: "rbwm.windowSession.\(firstID)")
            defaults.removeObject(forKey: "rbwm.windowSession.\(secondID)")
        }

        let first = WindowModel(
            initialTab: TabModel(location: .folder(URL(fileURLWithPath: "/tmp/first")), viewMode: .grid),
            sessionID: firstID
        )
        first.tabs.append(TabModel(location: .recents, viewMode: .list))
        first.selectedTabID = first.tabs[1].id
        let selectedID = first.selectedTabID
        first.persistSession()

        let second = WindowModel(
            initialTab: TabModel(location: .folder(URL(fileURLWithPath: "/tmp/second")), viewMode: .columns),
            sessionID: secondID
        )
        second.persistSession()

        let restoredFirst = WindowModel(
            initialTab: TabModel(location: .recents, viewMode: .grid),
            sessionID: firstID
        )
        let restoredSecond = WindowModel(
            initialTab: TabModel(location: .recents, viewMode: .grid),
            sessionID: secondID
        )

        XCTAssertEqual(restoredFirst.tabs.count, 2)
        XCTAssertEqual(restoredFirst.selectedTabID, selectedID)
        XCTAssertEqual(restoredSecond.tabs.count, 1)
        XCTAssertEqual(restoredFirst.tabs[0].location, .folder(URL(fileURLWithPath: "/tmp/first")))
        XCTAssertEqual(restoredSecond.tabs[0].location, .folder(URL(fileURLWithPath: "/tmp/second")))
    }

    func testRetiredTagLocationRestoresAsRecents() throws {
        let data = Data(#"{"tag":{"_0":"Mars"}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Location.self, from: data), .recents)
    }

    func testRetiredSmartFolderLocationRestoresAsRecents() throws {
        let data = Data(#"{"smartFolder":{"_0":{}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Location.self, from: data), .recents)
    }

    func testSupportedLocationsRoundTripThroughCodable() throws {
        let folder = URL(fileURLWithPath: "/tmp/location")
        let query = SearchQuery(text: "report", scope: .recursive, root: folder, naturalLanguage: false)
        let locations: [Location] = [
            .folder(folder),
            .pinned,
            .recents,
            .search(query)
        ]

        for location in locations {
            let data = try JSONEncoder().encode(location)
            XCTAssertEqual(try JSONDecoder().decode(Location.self, from: data), location)
        }
    }
}
