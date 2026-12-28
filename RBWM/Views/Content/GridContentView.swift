import AppKit
import SwiftUI

private struct GridItemFramePreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: [URL: CGRect] = [:]

    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

/// Responsive item-card grid with marquee selection and folder drop targets.
struct GridContentView: View {
    @AppStorage("rbwm.clipboard.cutState") private var cutClipboardState = ""
    private struct PinnedParentGroup: Identifiable {
        let parentURL: URL
        let items: [FileItem]
        var id: String { parentURL.standardizedFileURL.path }
        var title: String {
            parentURL.lastPathComponent.isEmpty
                ? FileManager.default.displayName(atPath: parentURL.path)
                : parentURL.lastPathComponent
        }
    }

    let folders: [FileItem]
    let files: [FileItem]
    var tabID: UUID = UUID()
    @Binding var selection: Set<FileItem.ID>
    var gridSpacing: CGFloat = Metrics.gridGap
    var showIconPreview = false
    var pinnedPaths: Set<String> = []
    var pinnedHomepageGroups = false
    var folderURL: URL?
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    var onDrop: ([URL], URL) -> Void = { _, _ in }

    @State private var selectionAnchorID: FileItem.ID?
    @State private var quickLookURL: URL?
    @State private var itemFrames: [URL: CGRect] = [:]
    @State private var dragOrigin: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var selectionBeforeDrag = Set<FileItem.ID>()
    @FocusState private var contentFocused: Bool
    @Environment(FolderColorStore.self) private var folderColors

    private var allItems: [FileItem] { folders + files }
    private var selectionCoordinateSpace: String { "rbwm-grid-selection-\\(tabID.uuidString)" }
    private var pinnedItems: [FileItem] {
        allItems.filter { pinnedPaths.contains($0.url.standardizedFileURL.path) }
    }
    private var unpinnedFolders: [FileItem] {
        folders.filter { !pinnedPaths.contains($0.url.standardizedFileURL.path) }
    }
    private var unpinnedFiles: [FileItem] {
        files.filter { !pinnedPaths.contains($0.url.standardizedFileURL.path) }
    }
    private var pinnedParentGroups: [PinnedParentGroup] {
        Dictionary(grouping: pinnedItems, by: { $0.url.deletingLastPathComponent().standardizedFileURL })
            .map { parentURL, items in
                PinnedParentGroup(
                    parentURL: parentURL,
                    items: items.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                )
            }
            .sorted {
                let comparison = $0.title.localizedStandardCompare($1.title)
                return comparison == .orderedSame
                    ? $0.parentURL.path.localizedStandardCompare($1.parentURL.path) == .orderedAscending
                    : comparison == .orderedAscending
            }
    }
    private var cardColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 188), spacing: 12)]
    }
    private var dragSelectionRect: CGRect? {
        guard let dragOrigin, let dragCurrent else { return nil }
        return CGRect(
            x: min(dragOrigin.x, dragCurrent.x),
            y: min(dragOrigin.y, dragCurrent.y),
            width: abs(dragCurrent.x - dragOrigin.x),
            height: abs(dragCurrent.y - dragOrigin.y)
        )
    }

    var body: some View {
        let dragSelection = FileDragSelection(
            selectedURLs: allItems.filter { selection.contains($0.id) }.map(\.url)
        )
        ScrollView {
            VStack(alignment: .leading, spacing: gridSpacing) {
                if pinnedHomepageGroups {
                    ForEach(pinnedParentGroups) { group in
                        gridSection(title: group.title, items: group.items, columns: cardColumns, dragSelection: dragSelection) { item in
                            card(for: item)
                        }
                    }
                } else {
                    if !pinnedItems.isEmpty {
                        gridSection(
                            title: String(localized: "grid.pinned", defaultValue: "Pinned"),
                            items: pinnedItems,
                            columns: cardColumns,
                            dragSelection: dragSelection
                        ) { item in
                            card(for: item)
                        }
                    }
                    let unpinnedItems = unpinnedFolders + unpinnedFiles
                    if !unpinnedItems.isEmpty {
                        gridSection(title: nil, items: unpinnedItems, columns: cardColumns, dragSelection: dragSelection) { item in
                            card(for: item)
                        }
                    }
                }
            }
            .padding(16)
        }
        .coordinateSpace(name: selectionCoordinateSpace)
        .onPreferenceChange(GridItemFramePreferenceKey.self) { itemFrames = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named(selectionCoordinateSpace))
                .onChanged(updateMarqueeSelection)
                .onEnded { _ in
                    dragOrigin = nil
                    dragCurrent = nil
                    selectionBeforeDrag.removeAll()
                }
        )
        .overlay(alignment: .topLeading) {
            if let rect = dragSelectionRect {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.12))
                    .overlay(Rectangle().stroke(Color.accentColor.opacity(0.85), lineWidth: 1))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .focusable()
        .focused($contentFocused)
        .focusEffectDisabled()
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard let folderURL else { return }
                    onBackgroundAction(.openInTerminal, folderURL)
                }
        }
        .contextMenu {
            if let folderURL {
                FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
            }
        }
        .quickLookPreview($quickLookURL, in: allItems.map(\.url))
        .onReceive(NotificationCenter.default.publisher(for: .rbwmQuickLookSelected)) { notification in
            guard let request = notification.object as? QuickLookRequest,
                  request.tabID == tabID,
                  allItems.contains(where: { $0.url == request.url }) else { return }
            quickLookURL = request.url
        }
        .onKeyPress(.leftArrow) { moveSelection(by: -1) }
        .onKeyPress(.upArrow) { moveSelection(by: -1) }
        .onKeyPress(.rightArrow) { moveSelection(by: 1) }
        .onKeyPress(.downArrow) { moveSelection(by: 1) }
        .onKeyPress(.escape) {
            guard !selection.isEmpty else { return .ignored }
            selection.removeAll()
            selectionAnchorID = nil
            return .handled
        }
        .onKeyPress(.return) {
            guard let selected = allItems.first(where: { selection.contains($0.id) }) else { return .ignored }
            onOpen(selected)
            return .handled
        }
        .onKeyPress(.space) {
            guard let selectedID = selection.first,
                  let selectedItem = allItems.first(where: { $0.id == selectedID }) else { return .ignored }
            quickLookURL = selectedItem.url
            return .handled
        }
    }

    private func updateMarqueeSelection(_ value: DragGesture.Value) {
        if dragOrigin == nil {
            guard !itemFrames.values.contains(where: { $0.contains(value.startLocation) }) else { return }
            dragOrigin = value.startLocation
            selectionBeforeDrag = NSEvent.modifierFlags.contains(.command) ? selection : []
        }
        guard let dragOrigin else { return }
        _ = dragOrigin  // Silence SwiftLint no-usage warning
        dragCurrent = value.location
        guard let rect = dragSelectionRect else { return }
        let intersecting = Set(itemFrames.compactMap { id, frame in
            rect.intersects(frame) ? id : nil
        })
        selection = selectionBeforeDrag.union(intersecting)
    }

    private func moveSelection(by offset: Int) -> KeyPress.Result {
        guard !allItems.isEmpty else { return .ignored }
        let currentIndex = allItems.firstIndex { selection.contains($0.id) }
        let nextIndex = currentIndex.map { $0 + offset } ?? (offset >= 0 ? 0 : allItems.count - 1)
        guard allItems.indices.contains(nextIndex) else { return .handled }
        let next = allItems[nextIndex]
        selection = [next.id]
        selectionAnchorID = next.id
        return .handled
    }

    private func select(_ item: FileItem) {
        let update = BrowserSelection.applying(
            itemID: item.id,
            orderedIDs: allItems.map(\.id),
            currentSelection: selection,
            anchorID: selectionAnchorID,
            modifiers: NSEvent.modifierFlags
        )
        selection = update.selectedIDs
        selectionAnchorID = update.anchorID
    }

    private func itemFramePreference(for item: FileItem) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: GridItemFramePreferenceKey.self,
                value: [item.url: proxy.frame(in: .named(selectionCoordinateSpace))]
            )
        }
    }

    private func gridSection<Card: View>(
        title: String?,
        items: [FileItem],
        columns: [GridItem],
        dragSelection: FileDragSelection,
        @ViewBuilder card: @escaping (FileItem) -> Card
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.headline).foregroundStyle(Color.textSecondary)
            }
            LazyVGrid(columns: columns, spacing: gridSpacing) {
                ForEach(items) { item in
                    let payload = dragSelection.payload(for: item.url)
                    card(item)
                        .overlay(alignment: .topTrailing) {
                            NativeFileDragHandle(urls: payload.urls)
                                .padding(6)
                        }
                        .opacity(FileCutClipboard.contains(
                            item.url,
                            state: cutClipboardState,
                            pasteboardChangeCount: NSPasteboard.general.changeCount
                        ) ? 0.52 : 1)
                        .contentShape(Rectangle())
                        .id(item.id)
                        .background { itemFramePreference(for: item) }
                        .onTapGesture(count: 2) {
                            contentFocused = true
                            onOpen(item)
                        }
                        .onTapGesture {
                            contentFocused = true
                            select(item)
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Click to select. Double-click to open. Drag across empty space to select multiple items.")
                        .accessibilityAction(.default) {
                            contentFocused = true
                            onOpen(item)
                        }
                        .contextMenu {
                            FileItemContextMenu(
                                item: item,
                                onAction: onAction,
                                onQuickLook: { quickLookURL = $0.url },
                                isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path)
                            )
                        }
                        .draggable(payload, preview: { FileDragPreview(urls: payload.urls) })
                        .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory) { urls in
                            onDrop(urls, item.url)
                        }
                }
            }
        }
    }

    @ViewBuilder
    private func card(for item: FileItem) -> some View {
        FileItemGridCard(
            item: item,
            isSelected: selection.contains(item.id),
            isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path),
            showIconPreview: showIconPreview,
            folderColor: item.isDirectory ? folderColors.color(for: item.url) : nil
        )
    }
}

#if DEBUG
#Preview {
    GridContentView(folders: PreviewFixtures.folderItems, files: PreviewFixtures.fileItems,
                    selection: .constant([]))
        .environment(FolderColorStore.shared)
        .frame(width: 940, height: 600)
}
#endif
