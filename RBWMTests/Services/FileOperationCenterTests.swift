import XCTest
@testable import RBWM

@MainActor
final class FileOperationCenterTests: XCTestCase {
    func testConcurrentBatchesAreQueuedAndRunSequentially() async {
        let center = FileOperationCenter()
        var firstStarted = false
        var secondStarted = false
        var continuation: CheckedContinuation<Void, Never>?
        var secondContinuation: CheckedContinuation<Void, Never>?
        let first = Task {
            await center.runBatch(
                title: "First",
                items: [URL(fileURLWithPath: "/tmp/first")]
            ) { _ in
                firstStarted = true
                await withCheckedContinuation { continuation = $0 }
                throw FileOperationError.failed("first batch failure")
            }
        }

        while !firstStarted { await Task.yield() }
        let second = Task {
            await center.runBatch(title: "Second", items: [URL(fileURLWithPath: "/tmp/second")]) { _ in
                secondStarted = true
                await withCheckedContinuation { secondContinuation = $0 }
            }
        }
        while center.queuedCount != 1 { await Task.yield() }
        XCTAssertFalse(secondStarted)
        XCTAssertEqual(center.progress?.title, "First")
        XCTAssertEqual(center.queuedTitles, ["Second"])

        continuation?.resume()
        while !secondStarted { await Task.yield() }
        XCTAssertEqual(center.progress?.title, "Second")
        let firstResult = await first.value
        secondContinuation?.resume()
        let secondResult = await second.value
        XCTAssertEqual(firstResult.title, "First")
        XCTAssertEqual(firstResult.completed, 0)
        XCTAssertEqual(firstResult.errorMessage, "first: first batch failure")
        XCTAssertEqual(secondResult.title, "Second")
        XCTAssertEqual(secondResult.completed, 1)
        XCTAssertEqual(secondResult.state, .completed)
        XCTAssertEqual(center.queuedCount, 0)
    }

    func testRunBatchReportsProgressAndCompletion() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        let result = await center.runBatch(title: "Copying", items: items) { _ in }
        let progress = center.progress
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.completed, 3)
        XCTAssertEqual(progress?.completed, 3)
        XCTAssertEqual(progress?.processed, 3)
        XCTAssertEqual(progress?.total, 3)
        XCTAssertEqual(progress?.fractionCompleted, 1)
        XCTAssertEqual(progress?.state, .completed)
    }

    func testFailureCountsAsProcessedButNotSuccessful() async {
        let center = FileOperationCenter()
        let items = (0..<2).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        let result = await center.runBatch(title: "Copying", items: items) { item in
            if item.lastPathComponent == "item-0" {
                throw FileOperationError.failed("test failure")
            }
        }
        XCTAssertEqual(result.completed, 1)
        XCTAssertEqual(result.errorMessage, "item-0: test failure")
        XCTAssertEqual(center.progress?.completed, 1)
        XCTAssertEqual(center.progress?.processed, 2)
        XCTAssertEqual(center.progress?.fractionCompleted, 1)
        if case .completedWithErrors = result.state {
            XCTAssertTrue(true)
        } else {
            XCTFail("Expected a terminal error state")
        }
    }

    func testCancellationStopsBetweenItemsAndKeepsCompletedWork() async {
        let center = FileOperationCenter()
        let items = (0..<5).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        var processed: [URL] = []
        let result = await center.runBatch(title: "Moving", items: items) { item in
            processed.append(item)
            if processed.count == 2 { center.cancelCurrent() }
        }
        XCTAssertEqual(result.state, .cancelled)
        XCTAssertEqual(result.completed, 2)
        XCTAssertEqual(processed.count, 2)
        XCTAssertEqual(center.progress?.completed, 2)
        XCTAssertEqual(center.progress?.processed, 2)
        XCTAssertEqual(center.progress?.state, .cancelled)
    }

    func testCancellationPreservesEarlierFailures() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        let result = await center.runBatch(title: "Moving", items: items) { item in
            if item.lastPathComponent == "item-0" {
                throw FileOperationError.failed("first item failed")
            }
            if item.lastPathComponent == "item-1" {
                center.cancelCurrent()
            }
        }
        XCTAssertEqual(result.completed, 1)
        XCTAssertEqual(result.processed, 2)
        XCTAssertEqual(result.errorMessage, "item-0: first item failed")
        if case .cancelledWithErrors(let message) = result.state {
            XCTAssertTrue(message.contains("first item failed"))
        } else {
            XCTFail("Expected cancellation with retained failure information")
        }
    }

    func testCancellationDuringFinalItemStillReportsCompletion() async {
        let center = FileOperationCenter()
        let result = await center.runBatch(title: "Compressing", items: [URL(fileURLWithPath: "/tmp/last-item")]) { _ in
            center.cancelCurrent()
        }
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(center.progress?.completed, 1)
        XCTAssertEqual(center.progress?.state, .completed)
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
        _ = await center.runBatch(title: "Working", items: [URL(fileURLWithPath: "/tmp/item")]) { _ in }
        center.dismiss()
        XCTAssertNil(center.progress)
    }

    func testApplicationQueueSerializesOperationsSubmittedFromDifferentWindows() async {
        let firstWindowCenter = FileOperationCenter.shared
        let secondWindowCenter = FileOperationCenter.shared
        XCTAssertTrue(firstWindowCenter === secondWindowCenter)

        var firstStarted = false
        var secondStarted = false
        var releaseFirst: CheckedContinuation<Void, Never>?

        let first = Task {
            await firstWindowCenter.runBatch(
                title: "Window A operation",
                items: [URL(fileURLWithPath: "/tmp/rbwm-window-a")]
            ) { _ in
                firstStarted = true
                await withCheckedContinuation { releaseFirst = $0 }
            }
        }

        while !firstStarted { await Task.yield() }

        let second = Task {
            await secondWindowCenter.runBatch(
                title: "Window B operation",
                items: [URL(fileURLWithPath: "/tmp/rbwm-window-b")]
            ) { _ in
                secondStarted = true
            }
        }

        while secondWindowCenter.queuedCount == 0 { await Task.yield() }
        XCTAssertFalse(secondStarted, "A second window must not start work beside the active application job.")

        releaseFirst?.resume()
        _ = await first.value
        _ = await second.value
        XCTAssertTrue(secondStarted)
        XCTAssertEqual(secondWindowCenter.queuedCount, 0)
    }

    func testByteProgressIsPublishedDuringAnItemBeforeItCompletes() async {
        let center = FileOperationCenter()
        var releaseCopy: CheckedContinuation<Void, Never>?
        let item = URL(fileURLWithPath: "/tmp/rbwm-byte-progress")
        let task = Task {
            await center.runBatchWithByteProgress(
                title: "Copying",
                items: [item],
                bytesTotal: 100
            ) { _, reportBytes in
                reportBytes(25)
                await withCheckedContinuation { releaseCopy = $0 }
                reportBytes(35)
            }
        }

        while center.progress?.bytesProcessed != 25 { await Task.yield() }
        XCTAssertEqual(center.progress?.completed, 0)
        XCTAssertEqual(center.progress?.currentItem, item.lastPathComponent)
        releaseCopy?.resume()
        let result = await task.value
        XCTAssertEqual(result.bytesProcessed, 60)
        XCTAssertEqual(result.bytesTotal, 100)
        XCTAssertNil(result.currentItem)
        XCTAssertEqual(result.completed, 1)
        XCTAssertEqual(result.fractionCompleted, 1, "A completed sparse/clone copy must not remain visually incomplete.")
    }

    func testFailedItemsCanBeRetriedWithoutReprocessingSuccessfulItems() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/retry-\($0)") }
        var attempts: [String: Int] = [:]

        let result = await center.runBatchWithByteProgress(
            title: "Copy",
            items: items,
            bytesTotal: 0
        ) { item, _ in
            attempts[item.lastPathComponent, default: 0] += 1
            if item.lastPathComponent == "retry-1" && attempts[item.lastPathComponent] == 1 {
                throw FileOperationError.failed("temporary failure")
            }
        }

        XCTAssertEqual(result.completed, 2)
        XCTAssertEqual(center.retryableFailedItemCount, 1)
        center.retryFailedItems()
        while (attempts["retry-1"] ?? 0) != 2 { await Task.yield() }
        while center.progress?.title != "Retrying Copy" || center.progress?.state != .completed {
            await Task.yield()
        }
        XCTAssertEqual(attempts["retry-0"], 1)
        XCTAssertEqual(attempts["retry-1"], 2)
        XCTAssertEqual(attempts["retry-2"], 1)
        XCTAssertEqual(center.retryableFailedItemCount, 0)
        XCTAssertEqual(center.progress?.state, .completed)
    }

    func testSuccessfulNewJobClearsPreviousRetryableFailures() async {
        let center = FileOperationCenter()
        let item = URL(fileURLWithPath: "/tmp/retry-old")
        _ = await center.runBatchWithByteProgress(
            title: "First",
            items: [item],
            bytesTotal: 0
        ) { _, _ in
            throw FileOperationError.failed("temporary failure")
        }
        XCTAssertEqual(center.retryableFailedItemCount, 1)

        _ = await center.runBatchWithByteProgress(
            title: "Second",
            items: [URL(fileURLWithPath: "/tmp/new-success")],
            bytesTotal: 0
        ) { _, _ in }

        XCTAssertEqual(center.retryableFailedItemCount, 0)
    }

    func testByteProgressBatchCanDisableAutomaticRetry() async {
        let center = FileOperationCenter()
        let item = URL(fileURLWithPath: "/tmp/retry-disabled")
        _ = await center.runBatchWithByteProgress(
            title: "Recovery copy",
            items: [item],
            bytesTotal: 10,
            retryFailedItems: false
        ) { _, _ in
            throw FileOperationError.failed("ambiguous result")
        }

        XCTAssertEqual(center.retryableFailedItemCount, 0)
    }

}
