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
                GitPanel(folderURL: folderURL)
            case .comments:
                CommentsPanel(itemName: selectedItem?.name, folderURL: folderURL)
            case .info:
                InfoInspector(item: selectedItem, folderURL: folderURL, onClose: onClose)
            }
        }
        .background(Color.sidePanelBackground)
    }
}

#if DEBUG
#Preview {
    RightPanels(panel: .comments, selectedItem: PreviewFixtures.fileItems[0], folderURL: PreviewFixtures.folderURL)
        .frame(width: 320, height: 400)
}
#endif
