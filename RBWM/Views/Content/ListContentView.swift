import SwiftUI

/// Finder-like table view. Selecting rows supports multi-selection; double-click opens.
struct ListContentView: View {
    @AppStorage("rbwm.clipboard.cutState") private var cutClipboardState = ""
    let items: [FileItem]
    var tabID: UUID = UUID()
    @Binding var selection: Set<FileItem.ID>
    var gitStatus: GitStatus?
    var cardSize: CardSizePreset = .medium
    var pinnedPaths: Set<String> = []
    var folderURL: URL?
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    var onDrop: ([URL], URL) -> Void = { _, _ in }
    @Environment(\.rbwmTextScale) private var textScale
    @Environment(\.rbwmFontFace) private var fontFace
    @Environment(FolderColorStore.self) private var folderColors
    @State private var quickLookURL: URL?

    private var displayItems: [FileItem] {
        let pinned = items.filter { pinnedPaths.contains($0.url.standardizedFileURL.path) }
        let unpinned = items.filter { !pinnedPaths.contains($0.url.standardizedFileURL.path) }
        return pinned + unpinned
    }

    var body: some View {
        Table(displayItems, selection: $selection) {
            TableColumn("Name") { item in
                let payload = dragPayload(for: item)
                HStack(spacing: 7) {
                    SystemFileIcon(item: item, size: 16 * cardSize.scale)
                    if item.isDirectory, let color = folderColors.color(for: item.url) {
                        Circle().fill(color.swatch).frame(width: 7, height: 7)
                    }
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    if pinnedPaths.contains(item.url.standardizedFileURL.path) {
                        Image(systemName: "pin.fill")
                            .foregroundStyle(Color.textSecondary)
                    }
                    NativeFileDragHandle(urls: payload.urls)
                }
                .opacity(FileCutClipboard.contains(
                    item.url,
                    state: cutClipboardState,
                    pasteboardChangeCount: NSPasteboard.general.changeCount
                ) ? 0.52 : 1)
                .draggable(payload, preview: { FileDragPreview(urls: payload.urls) })
                .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory) { urls in
                    onDrop(urls, item.url)
                }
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
            if FeatureFlags.gitEnabled {
                TableColumn("Git") { item in
                    Text(Self.gitLabel(gitStatus?.entry(for: item.url)))
                        .font(MainFontCatalog.font(faceName: fontFace, size: 10 * textScale * cardSize.scale))
                        .foregroundStyle(Self.gitColor(gitStatus?.entry(for: item.url)))
                }
                .width(min: 75 * cardSize.scale)
            }
        }
        .font(MainFontCatalog.font(faceName: fontFace, size: 12 * textScale * cardSize.scale))
        .tint(Color.cardSelected)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard let folderURL else { return }
                    onBackgroundAction(.openInTerminal, folderURL)
                }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            if let item = displayItems.first(where: { ids.contains($0.id) }) {
                FileItemContextMenu(
                    item: item,
                    onAction: onAction,
                    onQuickLook: { quickLookURL = $0.url },
                    isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path)
                )
            } else if let folderURL {
                FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
            }
        } primaryAction: { ids in
            for id in ids {
                if let item = displayItems.first(where: { $0.id == id }) { onOpen(item) }
            }
        }
        .quickLookPreview($quickLookURL, in: displayItems.map(\.url))
        .onReceive(NotificationCenter.default.publisher(for: .rbwmQuickLookSelected)) { notification in
            guard let request = notification.object as? QuickLookRequest,
                  request.tabID == tabID,
                  displayItems.contains(where: { $0.url == request.url }) else { return }
            quickLookURL = request.url
        }
        .onKeyPress(.escape) {
            guard !selection.isEmpty else { return .ignored }
            selection.removeAll()
            return .handled
        }
        .onKeyPress(.space) {
            guard !selection.isEmpty else { return .ignored }
            if let selectedID = selection.first, let selectedItem = displayItems.first(where: { $0.id == selectedID }) {
                quickLookURL = selectedItem.url
                return .handled
            }
            return .ignored
        }
    }

    private func dragPayload(for item: FileItem) -> FileURLBatch {
        FileURLBatch.dragPayload(
            for: item.url,
            selectedURLs: displayItems.filter { selection.contains($0.id) }.map(\.url)
        )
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
        .environment(FolderColorStore.shared)
}
#endif
