import SwiftUI

/// Right-hand inspector slot. Exactly one panel is visible at a time.
struct RightPanels: View {
    let panel: RightPanel
    @Environment(\.openWindow) private var openWindow
    let selectedItem: FileItem?
    let folderURL: URL?
    var onClose: () -> Void = {}

    var body: some View {
        ZStack {
            switch panel {
            case .git:
                gitCard
                    .transition(.opacity)
            case .comments:
                CommentsPanel(itemName: selectedItem?.name, folderURL: folderURL)
                    .transition(.opacity)
            case .info:
                InfoInspector(item: selectedItem, folderURL: folderURL, onClose: onClose)
                    .transition(.opacity)
            }
        }
        .rbwmAnimate(panel.rawValue, using: RBWMMotion.content)
        .background(Color.sidePanelBackground)
    }

    private var gitCard: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return GitPanel(
            folderURL: folderURL,
            onOpenStandalone: {
                openWindow(value: GitWorkspaceWindow(
                    root: folderURL ?? FileManager.default.homeDirectoryForCurrentUser
                ))
            }
        )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.sidePanelBackground, in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
            .padding(8)
    }
}

#if DEBUG
#Preview {
    RightPanels(panel: .comments, selectedItem: PreviewFixtures.fileItems[0], folderURL: PreviewFixtures.folderURL)
        .frame(width: 320, height: 400)
}
#endif
