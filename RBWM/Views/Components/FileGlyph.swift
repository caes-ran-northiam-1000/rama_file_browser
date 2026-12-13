import SwiftUI

/// Semantic icon for a file or folder (design part 3: 40 pt file, 48 pt folder).
/// Decorative only, so VoiceOver reads the card's label instead.
struct FileGlyph: View {
    let glyph: FileGlyphMapping.Glyph
    var size: CGFloat = 40
    var tintOverride: Color?

    var body: some View {
        Group {
            if let assetName = glyph.assetName {
                Image(assetName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: glyph.symbolName)
                    .font(.system(size: size))
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(tintOverride ?? glyph.tint)
        .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview {
    HStack(spacing: 16) {
        FileGlyph(glyph: FileGlyphMapping.glyph(for: nil))
        FileGlyph(glyph: FileGlyphMapping.folder, size: 48)
        FileGlyph(glyph: FileGlyphMapping.generic, tintOverride: Color.textPrimary)
            .padding()
            .background(Color.cardSelected)
    }
    .padding()
}
#endif
