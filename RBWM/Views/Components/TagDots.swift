import SwiftUI

extension TagColor {
    /// The system color for each planet tag.
    var swatch: Color {
        switch self {
        case .mercury: Color.gray
        case .venus: Color.orange
        case .earth: Color.green
        case .mars: Color.red
        case .jupiter: Color.orange
        case .saturn: Color.yellow
        case .uranus: Color.cyan
        case .neptune: Color.blue
        case .pluto: Color.purple
        }
    }
}

/// A row of colored dots for a file's tags. Hidden when there are no tags.
struct TagDots: View {
    let tags: [TagColor]
    var diameter: CGFloat = 8

    var body: some View {
        if !tags.isEmpty {
            HStack(spacing: 3) {
                ForEach(tags, id: \.self) { tag in
                    Circle()
                        .fill(tag.swatch)
                        .frame(width: diameter, height: diameter)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tags.map { TagService.finderName(for: $0) }.joined(separator: ", "))
        }
    }
}

#if DEBUG
#Preview {
    VStack(spacing: 12) {
        TagDots(tags: [.mercury, .earth, .mars])
        TagDots(tags: TagColor.allCases)
        TagDots(tags: [])
    }
    .padding()
}
#endif
