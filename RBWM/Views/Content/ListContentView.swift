import SwiftUI

/// Finder-like table view. Selecting rows supports multi-selection; double-click opens.
struct ListContentView: View {
    let items: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    var gitStatus: GitStatus?
    var cardSize: CardSizePreset = .medium
    var folderURL: URL?
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    @Environment(\.rbwmTextScale) private var textScale
    @State private var quickLookURL: URL?

    var body: some View {
        Table(items, selection: $selection) {
            TableColumn("Name") { item in
                HStack(spacing: 7) {
                    SystemFileIcon(item: item, size: 16 * cardSize.scale)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                }
                .draggable(item.url)
            }
            .width(min: 180 * cardSize.scale, ideal: 260 * cardSize.scale)
            TableColumn("Date Modified") { item in
                Text(item.modified?.formatted(date: .abbreviated, time: .shortened) ?? "")
            }
            .width(min: 130 * cardSize.scale)
            TableColumn("Size") { item in
                Text(ByteFormat.string(from: item.size)).monospacedDigit()
            }
            .width(min: 80 * cardSize.scale)
            TableColumn("Kind") { item in Text(item.kind).lineLimit(1) }
                .width(min: 100 * cardSize.scale)
            TableColumn("Tags") { item in Text(item.tagNames.joined(separator: ", ")).lineLimit(1) }
                .width(min: 100 * cardSize.scale)
            if FeatureFlags.gitEnabled {
                TableColumn("Git") { item in
                    Text(Self.gitLabel(gitStatus?.entry(for: item.url)))
                        .font(.system(size: 10 * textScale * cardSize.scale))
                        .foregroundStyle(Self.gitColor(gitStatus?.entry(for: item.url)))
                }
                .width(min: 75 * cardSize.scale)
            }
        }
        .font(.system(size: 12 * textScale * cardSize.scale))
        .tint(Color.cardSelected)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard let folderURL else { return }
                    onBackgroundAction(.openInTerminal, folderURL)
                }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            if let item = items.first(where: { ids.contains($0.id) }) {
                FileItemContextMenu(item: item, onAction: onAction, onQuickLook: { quickLookURL = $0.url })
            } else if let folderURL {
                FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
            }
        } primaryAction: { ids in
            for id in ids {
                if let item = items.first(where: { $0.id == id }) { onOpen(item) }
            }
        }
        .quickLookPreview($quickLookURL, in: items.map(\.url))
        .onKeyPress(.space) {
            guard !selection.isEmpty else { return .ignored }
            if let selectedID = selection.first, let selectedItem = items.first(where: { $0.id == selectedID }) {
                quickLookURL = selectedItem.url
                return .handled
            }
            return .ignored
        }
    }

    private static func gitLabel(_ entry: GitEntry?) -> String {
        guard let entry else { return "" }
        if entry.isConflicted { return "Conflict" }
        if entry.isUntracked { return "Untracked" }
        if entry.index == .added || entry.worktree == .added { return "Added" }
        if entry.index == .deleted || entry.worktree == .deleted { return "Deleted" }
        if entry.index == .modified || entry.worktree == .modified { return "Modified" }
        if entry.index == .renamed || entry.worktree == .renamed { return "Renamed" }
        return "Changed"
    }

    private static func gitColor(_ entry: GitEntry?) -> Color {
        guard let entry else { return .secondary }
        return entry.isConflicted || entry.index == .deleted || entry.worktree == .deleted ? .red : .orange
    }
}

#if DEBUG
#Preview {
    ListContentView(items: PreviewFixtures.folderItems + PreviewFixtures.fileItems, selection: .constant([]))
        .frame(width: 720, height: 420)
}
#endif
