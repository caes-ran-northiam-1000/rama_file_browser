import XCTest
@testable import RBWM

@MainActor
final class FileOperationCenterTests: XCTestCase {
    func testRunBatchReportsProgressAndCompletion() async {
        let center = FileOperationCenter()
        let items = (0..<3).map { URL(fileURLWithPath: "/tmp/item-\($0)") }
        await center.runBatch(title: "Copying", items: items) { _ in }
        let progress = center.progress
        XCTAssertEqual(progress?.completed, 3)
        XCTAssertEqual(progress?.total, 3)
        XCTAssertEqual(progress?.fractionCompleted, 1)
        XCTAssertEqual(progress?.state, .completed)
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
        XCTAssertEqual(center.progress?.state, .cancelled)
    }

    func testDismissClearsTerminalOperation() async {
        let center = FileOperationCenter()
        await center.runBatch(title: "Working", items: [URL(fileURLWithPath: "/tmp/item")]) { _ in }
        center.dismiss()
        XCTAssertNil(center.progress)
    }
}
