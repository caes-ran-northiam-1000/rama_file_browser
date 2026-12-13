import XCTest
@testable import RBWM

final class ActivityLogBoundaryTests: XCTestCase {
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
}
