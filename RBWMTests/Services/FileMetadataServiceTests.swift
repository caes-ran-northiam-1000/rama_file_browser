import XCTest
@testable import RBWM

final class FileMetadataServiceTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-metadata-initial", isDirectory: true)
    private let service = FileMetadataService()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-metadata-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testReadsFileMetadataWithoutChangingContents() async throws {
        let file = root.appendingPathComponent("metadata.txt")
        try Data("known content".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)

        let metadata = try await service.metadata(for: file)
        XCTAssertEqual(metadata.url, file)
        XCTAssertEqual(metadata.size, 13)
        XCTAssertEqual(metadata.permissions, "0640")
        XCTAssertNotNil(metadata.createdAt)
        XCTAssertNotNil(metadata.modifiedAt)
        XCTAssertNotNil(metadata.owner)
        XCTAssertTrue(metadata.isReadable)
        XCTAssertFalse(metadata.isDirectory)
        XCTAssertEqual(try Data(contentsOf: file), Data("known content".utf8))
    }

    func testReadsDirectoryAndSymbolicLinkMetadata() async throws {
        let folder = root.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("target.txt")
        try Data("target".utf8).write(to: target)
        let link = root.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let directoryMetadata = try await service.metadata(for: folder)
        let linkMetadata = try await service.metadata(for: link)
        XCTAssertTrue(directoryMetadata.isDirectory)
        XCTAssertTrue(linkMetadata.isSymbolicLink)
        XCTAssertNotNil(linkMetadata.symbolicLinkDestination)
    }

}
