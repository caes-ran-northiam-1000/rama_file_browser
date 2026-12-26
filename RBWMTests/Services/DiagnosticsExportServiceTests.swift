import XCTest
@testable import RBWM

final class DiagnosticsExportServiceTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-diagnostics-initial", isDirectory: true)
    private var persistence: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-diagnostics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSnapshotContainsAggregateCountsButNoUserContentOrPaths() async throws {
        let activity = ActivityLog(store: persistence)
        let workspaces = WorkspaceStore(store: persistence)
        let searches = SearchHistoryStore(store: persistence)
        try await seedPrivateData(activity: activity, workspaces: workspaces, searches: searches)

        let service = DiagnosticsExportService(
            activityLog: activity,
            workspaceStore: workspaces,
            searchHistoryStore: searches
        )
        let snapshot = await service.snapshot()
        XCTAssertEqual(snapshot.activityCount, 1)
        XCTAssertEqual(snapshot.activityCountsByKind["open"], 1)
        XCTAssertEqual(snapshot.savedWorkspaceCount, 1)
        XCTAssertEqual(snapshot.recentSearchCount, 1)
        try assertNoPrivateMarkers(in: snapshot)
    }

    private func seedPrivateData(
        activity: ActivityLog,
        workspaces: WorkspaceStore,
        searches: SearchHistoryStore
    ) async throws {
        let privatePath = "/Users/private/CONFIDENTIAL-FILE-NAME.txt"
        try await activity.record(
            .open,
            "CONFIDENTIAL-ACTIVITY-TEXT",
            location: URL(fileURLWithPath: privatePath),
            details: "CONFIDENTIAL-ACTIVITY-DETAILS"
        )
        try await searches.record(SearchHistoryEntry(
            query: "CONFIDENTIAL-SEARCH-TERM",
            root: URL(fileURLWithPath: "/Users/private/SECRET-SEARCH-ROOT"),
            scope: .recursive,
            naturalLanguage: false,
            searchContents: true
        ))
        let tab = TabSnapshot(
            location: .folder(URL(fileURLWithPath: "/Users/private/WORKSPACE-ROOT")),
            viewMode: .grid,
            sortKey: .name,
            sortAscending: true,
            backStack: [],
            forwardStack: [],
            selection: [],
            scrollAnchor: nil,
            filters: FilterSet()
        )
        try await workspaces.save(BrowserWorkspace(
            id: UUID(),
            name: "Private project",
            updatedAt: Date(),
            tabs: [tab],
            selectedTabID: tab.id,
            showSidebar: true,
            showPathBar: true,
            showToolbar: true,
            showHidden: false,
            cardSize: .medium,
            cornerStyle: .medium
        ))
    }

    private func assertNoPrivateMarkers(in snapshot: DiagnosticsSnapshot) throws {
        let encoder = JSONEncoder()
        let data = try encoder.encode(snapshot)
        let json = try XCTUnwrap(String(bytes: data, encoding: .utf8))
        XCTAssertFalse(json.contains("CONFIDENTIAL"))
        XCTAssertFalse(json.contains("/Users/private/CONFIDENTIAL-FILE-NAME.txt"))
        XCTAssertFalse(json.contains("SECRET-SEARCH-ROOT"))
        XCTAssertFalse(json.contains("WORKSPACE-ROOT"))
        XCTAssertFalse(json.contains("Private project"))
    }

    func testExportWritesAReadableJSONReport() async throws {
        let destination = directory.appendingPathComponent("diagnostics.json")
        let service = DiagnosticsExportService(
            activityLog: ActivityLog(store: persistence),
            workspaceStore: WorkspaceStore(store: persistence),
            searchHistoryStore: SearchHistoryStore(store: persistence)
        )
        let report = try await service.export(to: destination)
        let data = try Data(contentsOf: destination)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(DiagnosticsSnapshot.self, from: data)

        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(decoded.activityCount, report.activityCount)
        XCTAssertEqual(decoded.featureFlags, report.featureFlags)
        XCTAssertFalse(data.isEmpty)
    }

    func testSuggestedFileNameUsesStableJsonExtension() {
        let name = DiagnosticsExportService.suggestedFileName(now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(name.hasPrefix("RamaFileBrowser-Diagnostics-"))
        XCTAssertTrue(name.hasSuffix(".json"))
    }
}
