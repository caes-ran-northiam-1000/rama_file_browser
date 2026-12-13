import SwiftUI

extension TagColor {
    /// The system color for each standard Finder tag (D7).
    var swatch: Color {
        switch self {
        case .red: Color.red
        case .orange: Color.orange
        case .yellow: Color.yellow
        case .green: Color.green
        case .blue: Color.blue
        case .purple: Color.purple
        case .gray: Color.gray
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
        TagDots(tags: [.red, .green, .purple])
        TagDots(tags: TagColor.allCases)
        TagDots(tags: [])
    }
    .padding()
}
#endif
