import XCTest
@testable import RBWM

@MainActor
final class FileOperationCenterTests: XCTestCase {
    func testConcurrentBatchIsRejectedWithoutReplacingCurrentProgress() async {
        let center = FileOperationCenter()
        var didStart = false
        var continuation: CheckedContinuation<Void, Never>?
        let first = Task {
            await center.runBatch(
                title: "First",
                items: [URL(fileURLWithPath: "/tmp/first")]
            ) { _ in
                didStart = true
                await withCheckedContinuation { continuation = $0 }
            }
        }

        while !didStart { await Task.yield() }
        let secondStarted = await center.runBatch(title: "Second", items: []) { _ in }
        XCTAssertFalse(secondStarted)
        XCTAssertEqual(center.progress?.title, "First")

        continuation?.resume()
        _ = await first.value
    }

    func testRunBatchReportsProgressAndCompletion() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        await center.runBatch(title: "Copying", items: items) { _ in }
        let progress = center.progress
        XCTAssertEqual(progress?.completed, 3)
        XCTAssertEqual(progress?.processed, 3)
        XCTAssertEqual(progress?.total, 3)
        XCTAssertEqual(progress?.fractionCompleted, 1)
        XCTAssertEqual(progress?.state, .completed)
    }

    func testFailureCountsAsProcessedButNotSuccessful() async {
        let center = FileOperationCenter()
        let items = (0..<2).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        await center.runBatch(title: "Copying", items: items) { item in
            if item.lastPathComponent == "item-0" {
                throw FileOperationError.failed("test failure")
            }
        }
        XCTAssertEqual(center.progress?.completed, 1)
        XCTAssertEqual(center.progress?.processed, 2)
        XCTAssertEqual(center.progress?.fractionCompleted, 1)
        if case .completedWithErrors = center.progress?.state {
            XCTAssertTrue(true)
        } else {
            XCTFail("Expected a terminal error state")
        }
    }

    func testCancellationStopsBetweenItemsAndKeepsCompletedWork() async {
        let center = FileOperationCenter()
        let items = (0..<5).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        var processed: [URL] = []
        await center.runBatch(title: "Moving", items: items) { item in
            processed.append(item)
            if processed.count == 2 { center.cancelCurrent() }
        }
        XCTAssertEqual(processed.count, 2)
        XCTAssertEqual(center.progress?.completed, 2)
        XCTAssertEqual(center.progress?.processed, 2)
        XCTAssertEqual(center.progress?.state, .cancelled)
    }

    func testCancellationPreservesEarlierFailures() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        await center.runBatch(title: "Moving", items: items) { item in
            if item.lastPathComponent == "item-0" {
                throw FileOperationError.failed("first item failed")
            }
            if item.lastPathComponent == "item-1" {
                center.cancelCurrent()
            }
        }
        XCTAssertEqual(center.progress?.completed, 1)
        XCTAssertEqual(center.progress?.processed, 2)
        if case .cancelledWithErrors(let message) = center.progress?.state {
            XCTAssertTrue(message.contains("first item failed"))
        } else {
            XCTFail("Expected cancellation with retained failure information")
        }
    }

    func testCancellationDuringFinalItemStillReportsCompletion() async {
        let center = FileOperationCenter()
        await center.runBatch(title: "Compressing", items: [URL(fileURLWithPath: "/tmp/last-item")]) { _ in
            center.cancelCurrent()
        }
        XCTAssertEqual(center.progress?.completed, 1)
        XCTAssertEqual(center.progress?.state, .completed)
    }

    func testPausedBatchRejectsAnotherBatchWithoutReplacingProgress() async {
        let center = FileOperationCenter()
        var didPause = false
        var continuation: CheckedContinuation<Void, Never>?
        let first = Task {
            await center.runBatch(title: "First", items: [URL(fileURLWithPath: "/tmp/first")]) { _ in
                center.pauseCurrent()
                didPause = true
                await withCheckedContinuation { continuation = $0 }
            }
        }
        while !didPause { await Task.yield() }
        let secondStarted = await center.runBatch(title: "Second", items: []) { _ in }
        XCTAssertFalse(secondStarted)
        XCTAssertEqual(center.progress?.title, "First")
        center.cancelCurrent()
        continuation?.resume()
        _ = await first.value
    }

    func testPausedBatchWaitsUntilResumed() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/paused-\($0)") }
        var processed: [URL] = []
        let task = Task {
            await center.runBatch(title: "Copying", items: items) { item in
                processed.append(item)
                if processed.count == 1 { center.pauseCurrent() }
            }
        }
        while center.progress?.state != .paused { await Task.yield() }
        XCTAssertEqual(processed.count, 1)
        center.resumeCurrent()
        _ = await task.value
        XCTAssertEqual(processed.count, 3)
        XCTAssertEqual(center.progress?.state, .completed)
    }

    func testCancellingPausedBatchWakesWorkerAndKeepsCompletedItems() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/paused-cancel-\($0)") }
        var processed: [URL] = []
        let task = Task {
            await center.runBatch(title: "Moving", items: items) { item in
                processed.append(item)
                if processed.count == 1 { center.pauseCurrent() }
            }
        }
        while center.progress?.state != .paused { await Task.yield() }
        center.cancelCurrent()
        _ = await task.value
        XCTAssertEqual(processed.count, 1)
        XCTAssertEqual(center.progress?.completed, 1)
        XCTAssertEqual(center.progress?.state, .cancelled)
    }

    func testDismissClearsTerminalOperation() async {
        let center = FileOperationCenter()
        await center.runBatch(title: "Working", items: [URL(fileURLWithPath: "/tmp/item")]) { _ in }
        center.dismiss()
        XCTAssertNil(center.progress)
    }
}
