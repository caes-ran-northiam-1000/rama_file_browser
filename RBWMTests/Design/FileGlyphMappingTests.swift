import XCTest
import AppKit
import UniformTypeIdentifiers
@testable import RBWM

/// Every SF Symbol name used by FileGlyphMapping must exist on this macOS (brief §5, §16).
final class FileGlyphMappingTests: XCTestCase {

    func testEverySymbolNameExists() {
        var names = [FileGlyphMapping.folder.symbolName, FileGlyphMapping.generic.symbolName]
        let types: [UTType?] = [
            .pdf, .png, .mpeg4Movie, .mp3, .zip, .swiftSource, .plainText, nil
        ]
        names += types.map { FileGlyphMapping.glyph(for: $0).symbolName }

        for name in Set(names) {
            XCTAssertNotNil(
                NSImage(systemSymbolName: name, accessibilityDescription: nil),
                "SF Symbol \"\(name)\" does not exist on this macOS"
            )
        }
    }

    func testPDFGetsRedRichText() {
        XCTAssertEqual(FileGlyphMapping.glyph(for: .pdf).symbolName, "doc.richtext.fill")
    }

    func testNilTypeFallsBackToGeneric() {
        XCTAssertEqual(FileGlyphMapping.glyph(for: nil), FileGlyphMapping.generic)
    }

    func testFolderGlyphUsesProvidedVectorAsset() {
        XCTAssertEqual(FileGlyphMapping.folder.assetName, "FolderIcon")
    }

    func testGenericFileGlyphUsesProvidedVectorAsset() {
        XCTAssertEqual(FileGlyphMapping.generic.assetName, "StandardFileIcon")
    }
}
