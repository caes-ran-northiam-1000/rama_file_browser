import XCTest
@testable import RBWM

/// Recents de-duplication and limits, and the activity log cap (brief §8.10).
final class RecentsAndActivityTests: XCTestCase {

    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-recents-initial", isDirectory: true)
    private var store: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-recents-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)  // best-effort cleanup of a temp folder
    }

    func testRecordingSameFileTwiceKeepsOneEntry() async throws {
        let file = directory.appendingPathComponent("a.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)

        let recents = RecentsStore(store: store)
        try await recents.load()
        try await recents.record(file)
        try await recents.record(file)
        let count = await recents.refs.count
        XCTAssertEqual(count, 1)
    }

    func testRecentsNeverExceedLimit() async throws {
        let recents = RecentsStore(store: store)
        try await recents.load()
        for index in 0..<(RecentsStore.limit + 5) {
            let file = directory.appendingPathComponent("f\(index).txt")
            try "x".write(to: file, atomically: true, encoding: .utf8)
            try await recents.record(file)
        }
        let count = await recents.refs.count
        XCTAssertEqual(count, RecentsStore.limit)
    }

    func testActivityLogKeepsNewestFiveHundredFirst() async throws {
        let log = ActivityLog(store: store)
        try await log.load()
        for index in 0..<(ActivityLog.limit + 5) {
            try await log.record(.open, "entry \(index)", location: directory)
        }
        let entries = await log.entries
        XCTAssertEqual(entries.count, ActivityLog.limit)
        XCTAssertEqual(entries.first?.text, "entry \(ActivityLog.limit + 4)")
    }

    func testFirstActivityRecordLoadsAndPreservesExistingHistory() async throws {
        let first = ActivityLog(store: store)
        try await first.record(.open, "earlier entry")

        let second = ActivityLog(store: store)
        try await second.record(.rename, "later entry")
        let entries = await second.entries

        XCTAssertEqual(entries.map(\.text), ["later entry", "earlier entry"])
    }

    func testActivityEntryOptionalMetadataDecodesFromLegacyJSON() throws {
        let legacy = #"{"id":"00000000-0000-0000-0000-000000000001","date":"2026-01-01T00:00:00Z","kind":"open","text":"legacy"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(ActivityEntry.self, from: Data(legacy.utf8))
        XCTAssertNil(entry.location)
        XCTAssertNil(entry.details)
        XCTAssertEqual(entry.text, "legacy")
    }

    func testActivityLogClearRemovesPersistedEntries() async throws {
        let log = ActivityLog(store: store)
        try await log.record(.open, "open file", location: directory, details: "test details")
        try await log.clear()
        let cleared = await log.entries
        XCTAssertTrue(cleared.isEmpty)

        let restored = ActivityLog(store: store)
        try await restored.load()
        let entries = await restored.entries
        XCTAssertTrue(entries.isEmpty)
    }

    func testCorruptActivityLogStartsEmptyWithNotice() async throws {
        try Data("{ broken".utf8).write(to: directory.appendingPathComponent("activity-log.json"))
        let log = ActivityLog(store: store)
        try await log.load()
        let entries = await log.entries
        let notice = await log.notice
        XCTAssertTrue(entries.isEmpty)
        XCTAssertNotNil(notice)
    }
}
