import XCTest
@testable import RBWM

final class ActivityLogBoundaryTests: XCTestCase {
    private struct LegacyEntry: Codable, Sendable {
        let id: UUID
        let date: Date
        let kind: String
        let text: String
        let location: String?
        let details: String?

        init(
            kind: String,
            text: String,
            id: UUID = UUID(),
            date: Date = Date(),
            location: String? = nil,
            details: String? = nil
        ) {
            self.id = id
            self.date = date
            self.kind = kind
            self.text = text
            self.location = location
            self.details = details
        }
    }

    func testActivityTextAndDetailsAreBoundedBeforePersistence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-activity-bounds-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = ActivityLog(store: PersistenceStore(directory: directory))

        try await log.record(
            .quickAction,
            String(repeating: "A", count: ActivityLog.maximumTextLength + 20),
            details: String(repeating: "B", count: ActivityLog.maximumDetailsLength + 20)
        )

        let entries = await log.entries
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.text.count, ActivityLog.maximumTextLength)
        XCTAssertEqual(entry.details?.count, ActivityLog.maximumDetailsLength)
    }

    func testLoadBoundsLegacyHistoryAndFieldSizes() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-activity-legacy-bounds-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersistenceStore(directory: directory)
        let oversized = ActivityEntry(
            kind: .open,
            text: String(repeating: "T", count: ActivityLog.maximumTextLength + 100),
            location: String(repeating: "/", count: ActivityLog.maximumLocationLength + 100),
            details: String(repeating: "D", count: ActivityLog.maximumDetailsLength + 100)
        )
        let legacyEntries = [oversized] + (0..<ActivityLog.limit).map {
            ActivityEntry(kind: .open, text: "legacy \($0)")
        }
        try await store.save(legacyEntries, to: "activity-log.json")

        let log = ActivityLog(store: store)
        try await log.load()
        let loaded = await log.entries
        XCTAssertEqual(loaded.count, ActivityLog.limit)
        XCTAssertEqual(loaded[0].text.count, ActivityLog.maximumTextLength)
        XCTAssertEqual(loaded[0].location?.count, ActivityLog.maximumLocationLength)
        XCTAssertEqual(loaded[0].details?.count, ActivityLog.maximumDetailsLength)
    }

    func testLoadRemovesRetiredTagEventsFromHistory() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-activity-retired-tags-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersistenceStore(directory: directory)
        try await store.save([
            LegacyEntry(kind: "tag", text: "Old color tag"),
            LegacyEntry(kind: "open", text: "Opened item")
        ], to: "activity-log.json")

        let log = ActivityLog(store: store)
        try await log.load()

        let entries = await log.entries
        XCTAssertEqual(entries.map(\.text), ["Opened item"])
        let stored = try await store.load([ActivityEntry].self, from: "activity-log.json")
        let persisted = try XCTUnwrap(stored)
        XCTAssertEqual(persisted.map(\.text), ["Opened item"])
    }
}
