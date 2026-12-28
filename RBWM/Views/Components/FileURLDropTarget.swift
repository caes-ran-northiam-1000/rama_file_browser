import SwiftUI

private struct FileURLDropTarget: ViewModifier {
    let isEnabled: Bool
    let onDrop: ([URL]) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(
                for: FileURLBatch.self,
                action: { batches, _ in
                    accept(batches.flatMap(\.urls))
                },
                isTargeted: updateTarget
            )
            .dropDestination(
                for: URL.self,
                action: { urls, _ in accept(urls) },
                isTargeted: updateTarget
            )
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.themeAccent.opacity(0.14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.themeAccent.opacity(0.8), lineWidth: 1.5)
                        }
                        .allowsHitTesting(false)
                }
            }
    }

    private func accept(_ urls: [URL]) -> Bool {
        let batch = FileURLBatch(urls: urls)
        guard isEnabled, !batch.urls.isEmpty else { return false }
        onDrop(batch.urls)
        return true
    }

    private func updateTarget(_ targeted: Bool) {
        isTargeted = isEnabled && targeted
    }
}

extension View {
    func rbwmFileDropTarget(
        isEnabled: Bool = true,
        onDrop: @escaping ([URL]) -> Void
    ) -> some View {
        modifier(FileURLDropTarget(isEnabled: isEnabled, onDrop: onDrop))
    }
}
