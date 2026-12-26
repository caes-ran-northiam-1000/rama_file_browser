import SwiftUI

/// Right-hand inspector slot. Exactly one panel is visible at a time.
struct RightPanels: View {
    let panel: RightPanel
    let selectedItem: FileItem?
    let folderURL: URL?
    var onClose: () -> Void = {}

    var body: some View {
        ZStack {
            switch panel {
            case .git:
                gitCard
            case .comments:
                CommentsPanel(itemName: selectedItem?.name, folderURL: folderURL)
            case .info:
                InfoInspector(item: selectedItem, folderURL: folderURL, onClose: onClose)
            }
        }
        .background(Color.sidePanelBackground)
    }

    private var gitCard: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return GitPanel(folderURL: folderURL)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.cardBackground, in: shape)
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
