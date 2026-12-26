import Foundation
import XCTest
@testable import RBWM

final class SafeZipArchiveServiceTests: XCTestCase {
    private struct FixtureEntry {
        let path: String
        let data: Data
        let mode: UInt16
        init(_ path: String, _ text: String, mode: UInt16 = 0x81A4) {
            self.path = path
            data = Data(text.utf8)
            self.mode = mode
        }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rbwm-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    // swiftlint:disable:next function_body_length
    private func archive(_ entries: [FixtureEntry], at url: URL) throws {
        var local = Data()
        var central = Data()
        var offsets: [UInt32] = []
        for entry in entries {
            let name = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            offsets.append(UInt32(local.count))
            append(UInt32(0x04034B50), to: &local)
            append(UInt16(20), to: &local)
            append(UInt16(0), to: &local)
            append(UInt16(0), to: &local)
            append(UInt16(0), to: &local)
            append(UInt16(0), to: &local)
            append(crc, to: &local)
            append(UInt32(entry.data.count), to: &local)
            append(UInt32(entry.data.count), to: &local)
            append(UInt16(name.count), to: &local)
            append(UInt16(0), to: &local)
            local.append(name)
            local.append(entry.data)
        }
        for (index, entry) in entries.enumerated() {
            let name = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            append(UInt32(0x02014B50), to: &central)
            append(UInt16(0x0314), to: &central)
            append(UInt16(20), to: &central)
            append(UInt16(0), to: &central)
            append(UInt16(0), to: &central)
            append(UInt16(0), to: &central)
            append(UInt16(0), to: &central)
            append(crc, to: &central)
            append(UInt32(entry.data.count), to: &central)
            append(UInt32(entry.data.count), to: &central)
            append(UInt16(name.count), to: &central)
            append(UInt16(0), to: &central)
            append(UInt16(0), to: &central)
            append(UInt16(0), to: &central)
            append(UInt16(0), to: &central)
            append(UInt32(entry.mode) << 16, to: &central)
            append(offsets[index], to: &central)
            central.append(name)
        }
        var result = local
        let directoryOffset = UInt32(result.count)
        result.append(central)
        append(UInt32(0x06054B50), to: &result)
        append(UInt16(0), to: &result)
        append(UInt16(0), to: &result)
        append(UInt16(entries.count), to: &result)
        append(UInt16(entries.count), to: &result)
        append(UInt32(central.count), to: &result)
        append(directoryOffset, to: &result)
        append(UInt16(0), to: &result)
        try result.write(to: url)
    }

    private func append(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private func append(_ value: UInt32, to data: inout Data) {
        append(UInt16(value & 0xFFFF), to: &data)
        append(UInt16(value >> 16), to: &data)
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    func testListsAndExtractsValidArchiveWithoutOverwriting() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("fixture.zip")
        try archive([FixtureEntry("Docs/readme.md", "archive content"), FixtureEntry("Docs/", "", mode: 0x41ED)], at: archiveURL)
        let destination = root.appendingPathComponent("Extracted", isDirectory: true)

        let service = SafeZipArchiveService()
        let listing = try await service.list(archiveURL)
        XCTAssertEqual(listing.entries.count, 2)
        XCTAssertEqual(listing.uncompressedBytes, UInt64("archive content".utf8.count))
        _ = try await service.extract(archiveURL, to: destination)
        let extracted = try String(contentsOf: destination.appendingPathComponent("Docs/readme.md"), encoding: .utf8)
        XCTAssertEqual(extracted, "archive content")

        do {
            _ = try await service.extract(archiveURL, to: destination)
            XCTFail("Existing destinations must never be overwritten.")
        } catch let error as ZipArchiveError {
            XCTAssertEqual(error, .destinationExists(destination))
        }
    }

    func testRejectsTraversalAndAbsolutePaths() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let traversal = root.appendingPathComponent("traversal.zip")
        try archive([FixtureEntry("../outside.txt", "x")], at: traversal)
        do {
            _ = try await SafeZipArchiveService().list(traversal)
            XCTFail("Traversal paths must be rejected.")
        } catch let error as ZipArchiveError {
            XCTAssertEqual(error, .unsafeEntryPath("../outside.txt"))
        }

        let absolute = root.appendingPathComponent("absolute.zip")
        try archive([FixtureEntry("/tmp/outside.txt", "x")], at: absolute)
        do {
            _ = try await SafeZipArchiveService().list(absolute)
            XCTFail("Absolute paths must be rejected.")
        } catch let error as ZipArchiveError {
            XCTAssertEqual(error, .unsafeEntryPath("/tmp/outside.txt"))
        }
    }

    func testRejectsSymlinkEntries() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("symlink.zip")
        try archive([FixtureEntry("link", "outside.txt", mode: 0xA1FF)], at: archiveURL)
        do {
            _ = try await SafeZipArchiveService().list(archiveURL)
            XCTFail("Symlink entries must be rejected.")
        } catch let error as ZipArchiveError {
            XCTAssertEqual(error, .symbolicLinkNotAllowed("link"))
        }
    }

    func testRejectsCaseInsensitiveDuplicateAndParentFileCollisions() {
        let duplicates = [
            ZipArchiveEntry(path: "Readme.txt", compressedSize: 1, uncompressedSize: 1, isDirectory: false, isSymbolicLink: false, isSpecialFile: false),
            ZipArchiveEntry(path: "readme.TXT", compressedSize: 1, uncompressedSize: 1, isDirectory: false, isSymbolicLink: false, isSpecialFile: false)
        ]
        XCTAssertThrowsError(try SafeZipArchiveService.validate(duplicates))

        let collision = [
            ZipArchiveEntry(path: "folder", compressedSize: 1, uncompressedSize: 1, isDirectory: false, isSymbolicLink: false, isSpecialFile: false),
            ZipArchiveEntry(path: "folder/child.txt", compressedSize: 1, uncompressedSize: 1, isDirectory: false, isSymbolicLink: false, isSpecialFile: false)
        ]
        XCTAssertThrowsError(try SafeZipArchiveService.validate(collision))
    }

    func testRejectsExcessiveExpansionRatio() {
        let entries = [
            ZipArchiveEntry(path: "expanded.txt", compressedSize: 1, uncompressedSize: 2_000, isDirectory: false, isSymbolicLink: false, isSpecialFile: false)
        ]
        XCTAssertThrowsError(try SafeZipArchiveService.validate(entries)) { error in
            guard let zipError = error as? ZipArchiveError, case .resourceLimit = zipError else {
                return XCTFail("Expected resource-limit rejection.")
            }
        }
    }
}
