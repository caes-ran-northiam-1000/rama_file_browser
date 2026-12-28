import XCTest
@testable import RBWM

/// Opt-in microbenchmarks and real directory-listing measurements.
/// Set RBWM_RUN_PERFORMANCE_TESTS=1 after generating the standard fixtures.
final class FilePerformanceTests: XCTestCase {
    private var fixtureRoot: URL {
        URL(
            fileURLWithPath: ProcessInfo.processInfo.environment["RBWM_PERF_FIXTURE_ROOT"] ?? "perf-fixtures",
            isDirectory: true
        )
    }

    private func requirePerformanceRun() throws {
        guard ProcessInfo.processInfo.environment["RBWM_RUN_PERFORMANCE_TESTS"] == "1" else {
            throw XCTSkip("Set RBWM_RUN_PERFORMANCE_TESTS=1 to run the performance suite.")
        }
    }

    private func recordMeasurement(_ elapsed: Duration, name: String, environmentKey: String) {
        let seconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000
        let attachment = XCTAttachment(string: "\(name): \(seconds) seconds")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        print("RBWM_BENCHMARK_METRIC|\(name)|\(seconds)")
        if let budget = ProcessInfo.processInfo.environment[environmentKey].flatMap(Double.init) {
            XCTAssertLessThanOrEqual(
                seconds,
                budget,
                "\(name) took \(seconds)s; configured budget is \(budget)s (\(environmentKey))."
            )
        }
    }

    func testListTenThousandFiles() async throws {
        try requirePerformanceRun()
        let root = fixtureRoot.appendingPathComponent("files-10000", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path), "Run scripts/make_perf_fixtures.sh first.")
        let clock = ContinuousClock()
        let start = clock.now
        let items = try await FileSystemService().list(root, showHidden: false)
        recordMeasurement(start.duration(to: clock.now), name: "10,000 item listing", environmentKey: "RBWM_PERF_MAX_LIST_10K_SECONDS")
        XCTAssertEqual(items.count, 10_000)
    }

    func testListFiftyThousandFiles() async throws {
        try requirePerformanceRun()
        let root = fixtureRoot.appendingPathComponent("files-50000", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path), "Run scripts/make_perf_fixtures.sh first.")
        let clock = ContinuousClock()
        let start = clock.now
        let items = try await FileSystemService().list(root, showHidden: false)
        recordMeasurement(start.duration(to: clock.now), name: "50,000 item listing", environmentKey: "RBWM_PERF_MAX_LIST_50K_SECONDS")
        XCTAssertEqual(items.count, 50_000)
    }

    #if DEBUG
    func testSortTenThousandItemsPerformance() throws {
        try requirePerformanceRun()
        let items = Self.previewItems(count: 10_000)
        let clock = ContinuousClock()
        let start = clock.now
        let sorted = FileSort.sorted(items, by: .name, ascending: true)
        recordMeasurement(start.duration(to: clock.now), name: "Sorting 10,000 items", environmentKey: "RBWM_PERF_MAX_SORT_10K_SECONDS")
        XCTAssertEqual(sorted.count, 10_000)
    }

    func testSortAndMemoryFiftyThousandItems() throws {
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

    func testGitStatusSortFiftyThousandItemsPerformance() throws {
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

    func testDragSelectionLookupFiftyThousandItemsPerformance() throws {
        try requirePerformanceRun()
        let root = URL(fileURLWithPath: "/rbwm-drag-performance", isDirectory: true)
        let urls = (0..<50_000).map { root.appendingPathComponent("file_\($0).txt") }
        let selection = FileDragSelection(selectedURLs: Array(urls.prefix(25_000)))

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let matched = urls.reduce(into: 0) { count, url in
                if selection.payload(for: url).urls.count == 25_000 { count += 1 }
            }
            XCTAssertEqual(matched, 25_000)
        }
    }

    func testCutClipboardLookupFiftyThousandRowsPerformance() throws {
        try requirePerformanceRun()
        let root = URL(fileURLWithPath: "/rbwm-cut-performance", isDirectory: true)
        let urls = (0..<50_000).map { root.appendingPathComponent("file_\($0).txt") }
        let state = FileCutClipboard.encode(Array(urls.prefix(25_000)), pasteboardChangeCount: 77)

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let matched = urls.reduce(into: 0) { count, url in
                if FileCutClipboard.contains(url, state: state, pasteboardChangeCount: 77) {
                    count += 1
                }
            }
            XCTAssertEqual(matched, 25_000)
        }
    }

    func testSearchRankingAndFacetAggregationFiveThousandItemsPerformance() throws {
        try requirePerformanceRun()
        let items = Self.previewItems(count: 5_000)
        let root = URL(fileURLWithPath: "/rbwm-performance-preview", isDirectory: true)
        let query = SearchQuery(
            text: "file",
            scope: .recursive,
            root: root,
            naturalLanguage: false,
            searchContents: false
        )

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let ranked = SearchRankingService.rank(items, for: query)
            let facets = SearchRankingService.facets(for: items)
            XCTAssertEqual(ranked.count, 5_000)
            XCTAssertFalse(facets.facets.isEmpty)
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
