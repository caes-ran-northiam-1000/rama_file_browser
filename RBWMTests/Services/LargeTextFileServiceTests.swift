import Foundation
import XCTest
@testable import RBWM

final class LargeTextFileServiceTests: XCTestCase {
    private func makeFile(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-large-text-\(UUID().uuidString).txt")
        try data.write(to: url)
        return url
    }

    func testSparseIndexSeeksToRequestedLines() async throws {
        let text = (1...20_000).map { "line-\($0)" }.joined(separator: "\n")
        let url = try makeFile(Data(text.utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let service = LargeTextFileService()
        let index = try await service.makeIndex(for: url)
        let page = try await service.readPage(from: url, index: index, startingAt: 10_001, count: 25)
        XCTAssertEqual(index.lineCount, 20_000)
        XCTAssertEqual(page.firstLine, 10_001)
        XCTAssertEqual(page.lines.first, "line-10001")
        XCTAssertEqual(page.lines.last, "line-10025")
        XCTAssertTrue(page.hasMore)
        XCTAssertLessThan(index.lineOffsets.count, 50)
    }

    func testPageLimitAndLongLineTruncation() async throws {
        let longLine = String(repeating: "x", count: LargeTextFileService.maximumLineBytes + 100)
        let url = try makeFile(Data((longLine + "\nsecond").utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let service = LargeTextFileService()
        let index = try await service.makeIndex(for: url)
        let page = try await service.readPage(from: url, index: index, startingAt: 1, count: 999)
        XCTAssertEqual(page.lines.count, 2)
        XCTAssertEqual(page.truncatedLineCount, 1)
        XCTAssertTrue(page.lines[0].contains("[line truncated]"))
        XCTAssertEqual(page.lines[1], "second")
    }

    func testTruncatedLineEndingInsideUTF8ScalarKeepsValidPrefix() async throws {
        let prefix = String(repeating: "x", count: LargeTextFileService.maximumLineBytes - 1)
        let url = try makeFile(Data((prefix + "é" + "remaining\nnext").utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let service = LargeTextFileService()
        let index = try await service.makeIndex(for: url)
        let page = try await service.readPage(from: url, index: index, startingAt: 1)
        XCTAssertEqual(page.lines.first, prefix + "  … [line truncated]")
        XCTAssertEqual(page.lines.last, "next")
        XCTAssertEqual(page.truncatedLineCount, 1)
    }

    func testBinaryInputIsRejected() async throws {
        let url = try makeFile(Data([0x61, 0x62, 0x00, 0x63]))
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            _ = try await LargeTextFileService().makeIndex(for: url)
            XCTFail("Binary files should not be indexed.")
        } catch let error as LargeTextFileError {
            XCTAssertEqual(error, .binary)
        }
    }

    func testInvalidUTF8IsRejectedWhenVisible() async throws {
        let url = try makeFile(Data([0x61, 0xFF, 0x62]))
        defer { try? FileManager.default.removeItem(at: url) }
        let service = LargeTextFileService()
        let index = try await service.makeIndex(for: url)
        do {
            _ = try await service.readPage(from: url, index: index, startingAt: 1)
            XCTFail("Invalid UTF-8 must not be silently replaced.")
        } catch let error as LargeTextFileError {
            XCTAssertEqual(error, .unsupportedEncoding)
        }
    }

    func testStaleIndexIsRejected() async throws {
        let url = try makeFile(Data("first".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let service = LargeTextFileService()
        let index = try await service.makeIndex(for: url)
        try Data("changed-size".utf8).write(to: url)
        do {
            _ = try await service.readPage(from: url, index: index, startingAt: 1)
            XCTFail("A stale index must be rejected.")
        } catch let error as LargeTextFileError {
            XCTAssertEqual(error, .changedDuringRead)
        }
    }
}
