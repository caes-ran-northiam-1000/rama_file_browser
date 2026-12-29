import SwiftUI
import UniformTypeIdentifiers

/// Maps a file's content type to a valid SF Symbol and tint (design part 3).
/// Never store invented symbol names. Every name here is checked by FileGlyphMappingTests.
enum FileGlyphMapping {
    struct Glyph: Equatable {
        let symbolName: String
        let tint: Color
        let assetName: String?

        init(symbolName: String, tint: Color, assetName: String? = nil) {
            self.symbolName = symbolName
            self.tint = tint
            self.assetName = assetName
        }
    }

    static let folder = Glyph(symbolName: "folder.fill", tint: .secondary, assetName: "FolderIcon")
    static let generic = Glyph(symbolName: "doc.fill", tint: .gray, assetName: "StandardFileIcon")

    static func glyph(for type: UTType?) -> Glyph {
        guard let type else { return generic }
        if type.conforms(to: .pdf) {
            return Glyph(symbolName: "doc.richtext.fill", tint: .red)
        }
        if type.conforms(to: .image) {
            return Glyph(symbolName: "photo.fill", tint: .green)
        }
        if type.conforms(to: .movie) || type.conforms(to: .video) {
            return Glyph(symbolName: "film.fill", tint: .purple)
        }
        if type.conforms(to: .audio) {
            return Glyph(symbolName: "music.note", tint: .pink)
        }
        if type.conforms(to: .archive) {
            return Glyph(symbolName: "archivebox.fill", tint: .brown)
        }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) {
            return Glyph(symbolName: "chevron.left.forwardslash.chevron.right", tint: .blue)
        }
        return generic
    }
}
