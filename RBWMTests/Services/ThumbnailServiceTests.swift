import AppKit
import XCTest
@testable import RBWM

final class ThumbnailServiceTests: XCTestCase {
    @MainActor
    func testGeneratesAndReusesImageThumbnail() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-thumbnails-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("image.png")
        try imagePNG().write(to: file)

        let firstResult = await ThumbnailService.thumbnailImage(
            for: file,
            size: CGSize(width: 40, height: 40),
            cacheVersion: "test-v1"
        )
        let first = try XCTUnwrap(firstResult)
        XCTAssertGreaterThan(first.cgImage.width, 0)
        XCTAssertGreaterThan(first.cgImage.height, 0)

        let cachedResult = await ThumbnailService.thumbnailImage(
            for: file,
            size: CGSize(width: 40, height: 40),
            cacheVersion: "test-v1"
        )
        let cached = try XCTUnwrap(cachedResult)
        XCTAssertEqual(cached.cgImage.width, first.cgImage.width)
        XCTAssertEqual(cached.cgImage.height, first.cgImage.height)
    }

    @MainActor
    private func imagePNG() throws -> Data {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.systemRed.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 32)).fill()
        image.unlockFocus()

        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
