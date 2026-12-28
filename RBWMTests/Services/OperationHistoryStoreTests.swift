import XCTest
@testable import RBWM

final class OperationHistoryStoreTests: XCTestCase {
    private func makeStoreDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-operation-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func testActiveJobsAreMarkedInterruptedOnNextLaunchWithoutLosingProgress() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstLaunch = OperationHistoryStore(store: PersistenceStore(directory: directory))
        let operationID = UUID()
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let running = FileOperationProgress(
            id: operationID,
            title: "Copying items",
            completed: 1,
            processed: 1,
            total: 3,
            state: .running,
            bytesProcessed: 42,
            bytesTotal: 100,
            currentItem: "large-file.bin",
            failedItemCount: 0,
            startedAt: startedAt
        )
        try await firstLaunch.record(running)

        let nextLaunch = OperationHistoryStore(store: PersistenceStore(directory: directory))
        try await nextLaunch.markInterruptedJobs()
        let records = try await nextLaunch.recentRecords()

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].id, operationID)
        XCTAssertEqual(records[0].state, "Interrupted")
        XCTAssertEqual(records[0].processedItems, 1)
        XCTAssertEqual(records[0].bytesProcessed, 42)
        XCTAssertEqual(records[0].bytesTotal, 100)
    }

    func testCompletedJobsRemainCompletedAcrossLaunchReconciliation() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstLaunch = OperationHistoryStore(store: PersistenceStore(directory: directory))
        let completed = FileOperationProgress(
            id: UUID(),
            title: "Copy",
            completed: 2,
            processed: 2,
            total: 2,
            state: .completed,
            bytesProcessed: 100,
            bytesTotal: 100
        )
        try await firstLaunch.record(completed)

        let nextLaunch = OperationHistoryStore(store: PersistenceStore(directory: directory))
        try await nextLaunch.markInterruptedJobs()
        let records = try await nextLaunch.recentRecords()

        XCTAssertEqual(records.first?.state, "Completed")
    }

    func testStaleProgressCannotMovePersistedByteCountBackwards() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = OperationHistoryStore(store: PersistenceStore(directory: directory))
        let id = UUID()
        let now = Date()
        try await store.record(FileOperationProgress(
            id: id,
            title: "Copy",
            completed: 0,
            processed: 0,
            total: 1,
            state: .running,
            bytesProcessed: 80,
            bytesTotal: 100,
            startedAt: now
        ))
        try await store.record(FileOperationProgress(
            id: id,
            title: "Copy",
            completed: 0,
            processed: 0,
            total: 1,
            state: .running,
            bytesProcessed: 30,
            bytesTotal: 100,
            startedAt: now
        ))

        let records = try await store.recentRecords()
        XCTAssertEqual(records.first?.bytesProcessed, 80)
    }

    func testDismissedHistoryRecordStaysDismissedAfterReload() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = OperationHistoryStore(store: PersistenceStore(directory: directory))
        let recordID = UUID()
        try await store.record(FileOperationProgress(
            id: recordID,
            title: "Copy",
            completed: 1,
            processed: 1,
            total: 1,
            state: .completed
        ))

        try await store.dismiss(recordID)
        let reloadedStore = OperationHistoryStore(store: PersistenceStore(directory: directory))
        let records = try await reloadedStore.recentRecords()

        XCTAssertTrue(records.isEmpty)
    }

    func testConcurrentLaunchReconciliationSharesOneRecoveryPass() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstLaunch = OperationHistoryStore(store: PersistenceStore(directory: directory))
        let active = FileOperationProgress(
            id: UUID(),
            title: "Move",
            completed: 0,
            processed: 1,
            total: 2,
            state: .paused,
            bytesProcessed: 12,
            bytesTotal: 80
        )
        try await firstLaunch.record(active)

        let nextLaunch = OperationHistoryStore(store: PersistenceStore(directory: directory))
        async let first: Void = nextLaunch.markInterruptedJobs()
        async let second: Void = nextLaunch.markInterruptedJobs()
        try await first
        try await second

        let records = try await nextLaunch.recentRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.state, "Interrupted")
    }

}
