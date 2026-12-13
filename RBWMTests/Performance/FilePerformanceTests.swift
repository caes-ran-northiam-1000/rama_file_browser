import XCTest
@testable import RBWM

/// Opt-in microbenchmarks and real directory-listing measurements.
/// Set RBWM_RUN_PERFORMANCE_TESTS=1 and generate the standard fixtures first.
final class FilePerformanceTests: XCTestCase {
    private var fixtureRoot: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["RBWM_PERF_FIXTURE_ROOT"] ?? "perf-fixtures",
            isDirectory: true)
    }

    private func requirePerformanceRun() throws {
        guard ProcessInfo.processInfo.environment["RBWM_RUN_PERFORMANCE_TESTS"] == "1" else {
            throw XCTSkip("Set RBWM_RUN_PERFORMANCE_TESTS=1 to run the performance suite.")
        }
    }

    func testListTenThousandFiles() async throws {
        try requirePerformanceRun()
        let root = fixtureRoot.appendingPathComponent("files-10000", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path), "Run scripts/make_perf_fixtures.sh first.")

        let clock = ContinuousClock()
        let start = clock.now
        let items = try await FileSystemService().list(root, showHidden: false)
        let elapsed = start.duration(to: clock.now)

        XCTAssertEqual(items.count, 10_000)
        let attachment = XCTAttachment(string: "10,000 item listing: \(elapsed)")
        attachment.name = "10k directory listing"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testListFiftyThousandFiles() async throws {
        try requirePerformanceRun()
        let root = fixtureRoot.appendingPathComponent("files-50000", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path), "Run scripts/make_perf_fixtures.sh first.")

        let clock = ContinuousClock()
        let start = clock.now
        let items = try await FileSystemService().list(root, showHidden: false)
        let elapsed = start.duration(to: clock.now)

        XCTAssertEqual(items.count, 50_000)
        let attachment = XCTAttachment(string: "50,000 item listing: \(elapsed)")
        attachment.name = "50k directory listing"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    #if DEBUG
    func testSortTenThousandItemsPerformance() throws {
        try requirePerformanceRun()
        let items = Self.previewItems(count: 10_000)
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let sorted = FileSort.sorted(items, by: .name, ascending: true)
            XCTAssertEqual(sorted.count, 10_000)
        }
    }

    func testSortFiftyThousandItemsPerformance() throws {
        try requirePerformanceRun()
        let items = Self.previewItems(count: 50_000)
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let sorted = FileSort.sorted(items, by: .name, ascending: true)
            XCTAssertEqual(sorted.count, 50_000)
        }
    }

    func testFilterFiftyThousandItemsPerformance() throws {
        try requirePerformanceRun()
        let items = Self.previewItems(count: 50_000)
        var filters = FilterSet()
        filters.size = .small
        filters.date = .pastWeek
        let now = Date(timeIntervalSince1970: 1_700_050_000)

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let filtered = FilterSetFiltering.apply(items, filters: filters, now: now)
            XCTAssertEqual(filtered.count, 50_000)
        }
    }

    func testSortFiftyThousandItemsByGitStatusPerformance() throws {
        try requirePerformanceRun()
        let items = Self.previewItems(count: 50_000)
        let root = URL(fileURLWithPath: "/rbwm-performance-preview", isDirectory: true)
        let status = GitStatus(
            root: root,
            repoName: "benchmark",
            branch: "main",
            shortHead: nil,
            upstream: nil,
            ahead: 0,
            behind: 0,
            entries: []
        )

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let sorted = FileSort.sorted(items, by: .gitStatus, ascending: true, gitStatus: status)
            XCTAssertEqual(sorted.count, 50_000)
        }
    }

    private static func previewItems(count: Int) -> [FileItem] {
        let root = URL(fileURLWithPath: "/rbwm-performance-preview", isDirectory: true)
        return (0..<count).map { index in
            let name = String(format: "file_%06d.txt", index)
            return FileItem(
                preview: root.appendingPathComponent(name),
                name: name,
                isDirectory: false,
                size: Int64(index),
                modified: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(index)),
                kind: "Text Document"
            )
        }
    }
    #endif
}
