import XCTest
@testable import RBWM

/// Search scopes are local, recursive and cancellable; no network index is used.
final class SearchServiceTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-search-initial", isDirectory: true)
    private let service = SearchService()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-search-\(UUID().uuidString)", isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try "one".write(to: root.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
        try "two".write(to: nested.appendingPathComponent("deep-readme.md"), atomically: true, encoding: .utf8)
        try "three".write(to: nested.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testCurrentFolderSearchDoesNotReturnNestedMatches() async throws {
        let query = SearchQuery(text: "readme", scope: .currentFolder, root: root, naturalLanguage: false)
        let results = try await service.search(query)
        XCTAssertEqual(results.map(\.name), ["readme.txt"])
    }

    @MainActor
    func testSearchScopeChangesAreReflectedInTheRunKey() {
        let model = SearchModel(root: root, query: "readme")
        let recursiveKey = model.runKey(showHidden: false)

        model.scope = .currentFolder
        let folderKey = model.runKey(showHidden: false)
        XCTAssertNotEqual(folderKey, recursiveKey)

        model.scope = .global
        let globalKey = model.runKey(showHidden: false)
        XCTAssertNotEqual(globalKey, folderKey)
        XCTAssertTrue(model.isGlobal)

        model.isGlobal = false
        XCTAssertEqual(model.scope, .recursive)
    }

    func testRecursiveSearchReturnsNestedMatches() async throws {
        let query = SearchQuery(text: "readme", scope: .recursive, root: root, naturalLanguage: false)
        let results = try await service.search(query)
        XCTAssertEqual(Set(results.map(\.name)), Set(["readme.txt", "deep-readme.md"]))
    }

    func testRecursiveSearchRespectsHiddenFilePreference() async throws {
        let hidden = root.appendingPathComponent(".hidden-readme.txt")
        try "hidden".write(to: hidden, atomically: true, encoding: .utf8)
        let query = SearchQuery(text: "readme", scope: .recursive, root: root, naturalLanguage: false)

        let visibleOnly = try await service.search(query, showHidden: false)
        let includingHidden = try await service.search(query, showHidden: true)

        XCTAssertFalse(visibleOnly.contains { $0.name == ".hidden-readme.txt" })
        XCTAssertTrue(includingHidden.contains { $0.name == ".hidden-readme.txt" })
    }

    func testEmptyQueryReturnsNoResults() async throws {
        let query = SearchQuery(text: "   ", scope: .recursive, root: root, naturalLanguage: false)
        let results = try await service.search(query)
        XCTAssertTrue(results.isEmpty)
    }

    func testSuccessfulEmptySpotlightQueryDoesNotTriggerRecursiveFallback() throws {
        var fallbackWasCalled = false

        let results = SearchService.resolveGlobalResults(
            from: .completed([]),
            showHidden: false
        ) {
            fallbackWasCalled = true
            return []
        }

        XCTAssertTrue(results.isEmpty)
        XCTAssertFalse(fallbackWasCalled)
    }

    func testUnavailableSpotlightUsesRecursiveFallback() throws {
        var fallbackWasCalled = false

        _ = SearchService.resolveGlobalResults(
            from: .unavailable,
            showHidden: false
        ) {
            fallbackWasCalled = true
            return []
        }

        XCTAssertTrue(fallbackWasCalled)
    }

    func testSpotlightOutputParsesAbsolutePathsAndSkipsBlankLines() {
        let output = Data("\n/Users/example/Report one.pdf\n\n/Users/example/Projects\n".utf8)
        let urls = SearchService.parseSpotlightOutput(output)

        XCTAssertEqual(urls, [
            URL(fileURLWithPath: "/Users/example/Report one.pdf"),
            URL(fileURLWithPath: "/Users/example/Projects")
        ])
    }

    func testSpotlightOutputRejectsRelativePaths() {
        let output = Data("relative/file.txt\n/Users/example/file.txt\n".utf8)

        XCTAssertEqual(
            SearchService.parseSpotlightOutput(output),
            [URL(fileURLWithPath: "/Users/example/file.txt")]
        )
    }

    func testSpotlightOutputReturnsEmptyForInvalidUTF8() {
        XCTAssertTrue(SearchService.parseSpotlightOutput(Data([0xFF, 0xFE])).isEmpty)
    }

    func testStreamingSpotlightParserSkipsInvalidRecordsAndPreservesPartialSuffix() {
        var buffer = Data([0xFF, 0x0A])
        buffer.append(Data("/Users/example/valid.txt\n/Users/example/partial".utf8))

        let lines = SearchService.extractCompleteSpotlightLines(from: &buffer)

        XCTAssertEqual(lines, ["/Users/example/valid.txt"])
        XCTAssertEqual(String(data: buffer, encoding: .utf8), "/Users/example/partial")
    }

}
