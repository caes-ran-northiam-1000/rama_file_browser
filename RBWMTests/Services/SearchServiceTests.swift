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

        let beforeContentToggle = model.runKey(showHidden: false)
        model.searchContents = true
        XCTAssertNotEqual(model.runKey(showHidden: false), beforeContentToggle)
        model.searchContents = false

        model.isGlobal = false
        XCTAssertEqual(model.scope, .recursive)
    }

    func testContentSearchIsOptInAndFindsSupportedUTF8TextFiles() async throws {
        let matching = root.appendingPathComponent("content-only.md")
        try "the plum archive is stored here".write(to: matching, atomically: true, encoding: .utf8)

        let filenameOnly = SearchQuery(
            text: "plum",
            scope: .recursive,
            root: root,
            naturalLanguage: false
        )
        let contentQuery = SearchQuery(
            text: "plum",
            scope: .recursive,
            root: root,
            naturalLanguage: false,
            searchContents: true
        )

        let defaultResults = try await service.search(filenameOnly)
        let contentResults = try await service.search(contentQuery)

        XCTAssertFalse(defaultResults.contains { $0.url == matching })
        XCTAssertTrue(contentResults.contains { $0.url == matching })
    }

    func testContentSearchSkipsBinaryAndOversizedFiles() async throws {
        let binary = root.appendingPathComponent("binary.txt")
        try Data([0x6E, 0x65, 0x65, 0x64, 0x6C, 0x65, 0x00, 0x41]).write(to: binary)

        let oversized = root.appendingPathComponent("oversized.txt")
        var oversizedData = Data("needle".utf8)
        oversizedData.append(Data(repeating: 0x61, count: 2_097_152))
        try oversizedData.write(to: oversized)

        let query = SearchQuery(
            text: "needle",
            scope: .recursive,
            root: root,
            naturalLanguage: false,
            searchContents: true
        )
        let results = try await service.search(query)

        XCTAssertFalse(results.contains { $0.url == binary })
        XCTAssertFalse(results.contains { $0.url == oversized })
    }

    func testContentSearchDoesNotFollowFileSymlinksOutsideTheSearchRoot() async throws {
        let outside = root.deletingLastPathComponent()
            .appendingPathComponent("rbwm-outside-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: outside) }
        try "external secretneedle value".write(to: outside, atomically: true, encoding: .utf8)

        let link = root.appendingPathComponent("linked.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let query = SearchQuery(
            text: "secretneedle",
            scope: .recursive,
            root: root,
            naturalLanguage: false,
            searchContents: true
        )

        let results = try await service.search(query)
        XCTAssertFalse(results.contains { $0.url == link })
    }

    func testLegacySearchQueryDecodingDefaultsContentSearchToOff() throws {
        let data = Data(#"{"text":"name","scope":"recursive","naturalLanguage":false}"#.utf8)
        let query = try JSONDecoder().decode(SearchQuery.self, from: data)

        XCTAssertFalse(query.searchContents)
        XCTAssertNil(query.root)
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

    func testResultLimitTruncatesOnlyWhenAnotherMatchExists() async throws {
        let currentFolderQuery = SearchQuery(
            text: "readme",
            scope: .currentFolder,
            root: root,
            naturalLanguage: false
        )
        var currentFolderCount = 0
        var currentFolderWasTruncated = false
        for try await event in service.stream(currentFolderQuery, limit: 1) {
            switch event {
            case .items(let items):
                currentFolderCount += items.count
            case .truncated:
                currentFolderWasTruncated = true
            }
        }
        XCTAssertEqual(currentFolderCount, 1)
        XCTAssertFalse(currentFolderWasTruncated)

        let recursiveQuery = SearchQuery(
            text: "readme",
            scope: .recursive,
            root: root,
            naturalLanguage: false
        )
        var recursiveCount = 0
        var recursiveWasTruncated = false
        for try await event in service.stream(recursiveQuery, limit: 1) {
            switch event {
            case .items(let items):
                recursiveCount += items.count
            case .truncated:
                recursiveWasTruncated = true
            }
        }
        XCTAssertEqual(recursiveCount, 1)
        XCTAssertTrue(recursiveWasTruncated)
    }

    func testNonPositiveResultLimitsFinishWithoutEmittingMatches() async throws {
        let query = SearchQuery(text: "readme", scope: .recursive, root: root, naturalLanguage: false)
        for limit in [0, -1] {
            var emittedEvents = 0
            for try await _ in service.stream(query, limit: limit) {
                emittedEvents += 1
            }
            XCTAssertEqual(emittedEvents, 0, "A non-positive result limit must not emit events.")
        }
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

    func testDeveloperSearchSyntaxFiltersByExtensionAndPath() async throws {
        let matching = root.appendingPathComponent("nested/deep-invoice.md")
        try "invoice details".write(to: matching, atomically: true, encoding: .utf8)
        let excluded = root.appendingPathComponent("nested/skip-invoice.md")
        try "invoice details".write(to: excluded, atomically: true, encoding: .utf8)

        let query = SearchQuery(
            text: #"invoice ext:md -path:nested/skip-*.md"#,
            scope: .recursive,
            root: root,
            naturalLanguage: false
        )
        let results = try await service.search(query)
        XCTAssertTrue(results.contains { $0.url == matching })
        XCTAssertFalse(results.contains { $0.url == excluded })
        XCTAssertFalse(results.contains { $0.name == "readme.txt" })
    }

    func testFilterOnlySearchReturnsMatchingFiles() async throws {
        let query = SearchQuery(text: "ext:txt", scope: .recursive, root: root, naturalLanguage: false)
        let results = try await service.search(query)
        XCTAssertTrue(results.contains { $0.name == "readme.txt" })
        XCTAssertTrue(results.contains { $0.name == "notes.txt" })
        XCTAssertFalse(results.contains { $0.name == "deep-readme.md" })
    }

    func testMalformedDeveloperSyntaxIsReported() async throws {
        let query = SearchQuery(
            text: #"path:"unfinished"#,
            scope: .recursive,
            root: root,
            naturalLanguage: false
        )
        do {
            _ = try await service.search(query)
            XCTFail("Malformed quoted syntax should be reported.")
        } catch let error as DeveloperSearchSyntaxError {
            XCTAssertEqual(error, .unmatchedQuote)
        }
    }

}
