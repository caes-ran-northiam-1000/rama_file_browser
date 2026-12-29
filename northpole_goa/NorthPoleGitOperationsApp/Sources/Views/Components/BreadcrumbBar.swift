import SwiftUI

/// Clickable path segments for the current folder (design part 2).
struct BreadcrumbBar: View {
    let url: URL
    let onSelect: (URL) -> Void

    /// Every ancestor from the root down to the URL itself.
    private var segments: [URL] {
        Self.pathSegments(for: url)
    }

    static func pathSegments(for url: URL) -> [URL] {
        let components = url.standardizedFileURL.pathComponents
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        var result = [current]
        for component in components.dropFirst() {
            current.appendPathComponent(component)
            result.append(current)
        }
        return result
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .rbwmFont(size: 11)
                            .foregroundStyle(Color.textSecondary)
                            .accessibilityHidden(true)
                    }
                    Button(segment.lastPathComponent) { onSelect(segment) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.textPrimary)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 28)
    }
}

#if DEBUG
#Preview {
    BreadcrumbBar(url: PreviewFixtures.folderURL) { _ in }
        .frame(width: 480, height: 28)
}
#endif
