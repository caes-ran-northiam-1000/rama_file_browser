import AppKit
import SwiftUI

/// Miller-style column browser. Selection reveals folders; opening is a separate action.
struct ColumnsContentView: View {
    @AppStorage("rbwm.clipboard.cutState") private var cutClipboardState = ""
    let items: [FileItem]
    var tabID: UUID = UUID()
    @Binding var selection: Set<FileItem.ID>
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var pinnedPaths: Set<String> = []
    var folderURL: URL?
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    var onDrop: ([URL], URL) -> Void = { _, _ in }
    var showHidden = false
    var sortKey: SortKey = .name
    var sortAscending = true
    var filters = FilterSet()
    var gitStatus: GitStatus?
    var backgroundStyle: BackgroundStyle = .default

    @Environment(\.rbwmTextScale) private var textScale
    @Environment(\.rbwmFontFace) private var fontFace
    @Environment(FolderColorStore.self) private var folderColors
    @State private var columns: [[FileItem]] = []
    @State private var selectedURLs: [Int: URL] = [:]
    @State private var selectionAnchors: [Int: FileItem.ID] = [:]
    @State private var hoveredItemID: FileItem.ID?
    @State private var quickLookURL: URL?
    private let fileSystem = FileSystemService()

    var body: some View {
        let dragSelection = FileDragSelection(
            selectedURLs: selection.sorted {
                $0.standardizedFileURL.path.localizedStandardCompare($1.standardizedFileURL.path)
                    == .orderedAscending
            }
        )
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    let displayColumn = itemsForDisplay(column)
                    let pinnedColumn = displayColumn.filter {
                        pinnedPaths.contains($0.url.standardizedFileURL.path)
                    }
                    let unpinnedColumn = displayColumn.filter {
                        !pinnedPaths.contains($0.url.standardizedFileURL.path)
                    }
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            if !pinnedColumn.isEmpty {
                                sectionTitle("Pinned")
                                ForEach(pinnedColumn) { item in
                                    columnRow(item, columnIndex: index, columnItems: displayColumn, dragSelection: dragSelection)
                                }
                            }
                            ForEach(unpinnedColumn) { item in
                                columnRow(item, columnIndex: index, columnItems: displayColumn, dragSelection: dragSelection)
                            }
                        }
                        .padding(6)
                    }
                    .frame(width: 230 * cardSize.scale)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .background(
                        backgroundStyle == .default
                            ? Color.cardBackground.opacity(index.isMultiple(of: 2) ? 0.25 : 0.45)
                            : Color.clear
                    )
                    .background {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                guard let folderURL = contextFolderURL(forColumn: index) else { return }
                                onBackgroundAction(.openInTerminal, folderURL)
                            }
                    }
                    .contextMenu {
                        if let folderURL = contextFolderURL(forColumn: index) {
                            FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
                        }
                    }
                    Divider()
                }
            }
            .rbwmAnimate(columns.count, using: RBWMMotion.panel)
        }
        .onAppear { columns = [items] }
        .onChange(of: items.map(\.id)) { _, _ in resetColumns() }
        .onChange(of: filters) { _, _ in resetColumns() }
        .onChange(of: sortKey) { _, _ in resetColumns() }
        .onChange(of: sortAscending) { _, _ in resetColumns() }
        .quickLookPreview($quickLookURL, in: items.map(\.url))
        .onReceive(NotificationCenter.default.publisher(for: .rbwmQuickLookSelected)) { notification in
            guard let request = notification.object as? QuickLookRequest,
                  request.tabID == tabID,
                  items.contains(where: { $0.url == request.url }) else { return }
            quickLookURL = request.url
        }
        .onKeyPress(.space) {
            guard !selection.isEmpty else { return .ignored }
            if let selectedID = selection.first, let selectedItem = items.first(where: { $0.id == selectedID }) {
                quickLookURL = selectedItem.url
                return .handled
            }
            return .ignored
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFolderContentsChanged)) { notification in
            guard let changedURL = notification.object as? URL,
                  let columnIndex = columns.indices.first(where: {
                      contextFolderURL(forColumn: $0)?.standardizedFileURL == changedURL.standardizedFileURL
                  }),
                  columnIndex > 0 else { return }
            Task {
                do {
                    let children = try await fileSystem.list(changedURL, showHidden: showHidden)
                    let prepared = await prepareChildren(children, in: changedURL)
                    guard columns.indices.contains(columnIndex),
                          contextFolderURL(forColumn: columnIndex)?.standardizedFileURL == changedURL.standardizedFileURL
                    else { return }
                    columns[columnIndex] = prepared
                } catch {
                    columns = Array(columns.prefix(columnIndex + 1))
                }
            }
        }
    }

    private struct ColumnsRowKeyboardNavigation: ViewModifier {
        let item: FileItem
        let columnIndex: Int
        let columnItems: [FileItem]
        let moveSelection: (Int, [FileItem], Int) -> KeyPress.Result
        let moveToParentColumn: (Int) -> KeyPress.Result
        let selectAndNavigate: (FileItem, [FileItem], Int) -> Void
        let resetColumns: () -> Void
        let onOpen: (FileItem) -> Void
        let quickLook: (FileItem) -> KeyPress.Result

        func body(content: Content) -> some View {
            content
                .onKeyPress(.upArrow) { moveSelection(-1, columnItems, columnIndex) }
                .onKeyPress(.downArrow) { moveSelection(1, columnItems, columnIndex) }
                .onKeyPress(.leftArrow) { moveToParentColumn(columnIndex) }
                .onKeyPress(.rightArrow) {
                    guard item.isDirectory else { return .ignored }
                    selectAndNavigate(item, columnItems, columnIndex)
                    return .handled
                }
                .onKeyPress(.return) {
                    onOpen(item)
                    return .handled
                }
                .onKeyPress(.escape) {
                    resetColumns()
                    return .handled
                }
                .onKeyPress(.space) { quickLook(item) }
        }
    }

    private func columnRow(
        _ item: FileItem,
        columnIndex: Int,
        columnItems: [FileItem],
        dragSelection: FileDragSelection
    ) -> some View {
        let isSelected = selectedURLs[columnIndex] == item.url
        let isHovered = hoveredItemID == item.id
        let payload = dragSelection.payload(for: item.url)
        let button = Button {
            selectAndNavigate(item, in: columnItems, columnIndex: columnIndex)
        } label: {
            columnRowContent(item, isSelected: isSelected, isHovered: isHovered, payload: payload)
        }
        return button
            .modifier(ColumnsRowKeyboardNavigation(
                item: item,
                columnIndex: columnIndex,
                columnItems: columnItems,
                moveSelection: moveSelection,
                moveToParentColumn: moveToParentColumn,
                selectAndNavigate: selectAndNavigate,
                resetColumns: resetColumns,
                onOpen: onOpen,
                quickLook: quickLookKeyPress
            ))
            .buttonStyle(.plain)
            .rbwmAnimate("\(isSelected)|\(isHovered)", using: isSelected ? RBWMMotion.selection : RBWMMotion.hover)
            .opacity(FileCutClipboard.contains(
                item.url,
                state: cutClipboardState,
                pasteboardChangeCount: NSPasteboard.general.changeCount
            ) ? 0.52 : 1)
            .draggable(payload, preview: { FileDragPreview(urls: payload.urls) })
            .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory) { urls in
                onDrop(urls, item.url)
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen(item) })
            .onHover { hovered in
                hoveredItemID = hovered ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
            }
            .accessibilityHint(item.isDirectory ? "Select to browse this folder. Double-click to open it." : "Select to inspect. Double-click to open.")
            .contextMenu { itemContextMenu(for: item) }
    }

    private func columnRowContent(
        _ item: FileItem,
        isSelected: Bool,
        isHovered: Bool,
        payload: FileURLBatch
    ) -> some View {
                    HStack(spacing: 7) {
                        SystemFileIcon(item: item, size: 16 * cardSize.scale)
                        if item.isDirectory, let color = folderColors.color(for: item.url) {
                            Circle().fill(color.swatch).frame(width: 7, height: 7)
                        }
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if pinnedPaths.contains(item.url.standardizedFileURL.path) {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        NativeFileDragHandle(urls: payload.urls)
                        if item.isDirectory {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(MainFontCatalog.font(faceName: fontFace, size: 12 * textScale * cardSize.scale))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6 * cardSize.scale)
                    .background(
                        isSelected ? Color.cardSelected : isHovered ? Color.cardHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: cornerStyle.fileRadius, style: .continuous)
                    )
                    .contentShape(Rectangle())
    }

    private func selectAndNavigate(_ item: FileItem, in items: [FileItem], columnIndex: Int) {
        let modifiers = NSEvent.modifierFlags
        select(item, in: items, columnIndex: columnIndex)
        guard !modifiers.contains(.command), !modifiers.contains(.shift) else { return }
        guard item.isDirectory else {
            columns = Array(columns.prefix(columnIndex + 1))
            return
        }
        Task {
            do {
                let children = try await fileSystem.list(item.url, showHidden: showHidden)
                let prepared = await prepareChildren(children, in: item.url)
                guard selectedURLs[columnIndex] == item.url else { return }
                columns = Array(columns.prefix(columnIndex + 1)) + [prepared]
            } catch {
                columns = Array(columns.prefix(columnIndex + 1))
            }
        }
    }

    private func itemContextMenu(for item: FileItem) -> some View {
        FileItemContextMenu(
            item: item,
            onAction: onAction,
            onQuickLook: { quickLookURL = $0.url },
            isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path)
        )
    }

    private func itemsForDisplay(_ items: [FileItem]) -> [FileItem] {
        let pinned = items.filter { pinnedPaths.contains($0.url.standardizedFileURL.path) }
        let unpinned = items.filter { !pinnedPaths.contains($0.url.standardizedFileURL.path) }
        return pinned + unpinned
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(MainFontCatalog.font(faceName: fontFace, size: 11 * textScale))
            .foregroundStyle(Color.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 3)
    }

    private func moveSelection(
        by offset: Int,
        in columnItems: [FileItem],
        columnIndex: Int
    ) -> KeyPress.Result {
        guard let currentIndex = columnItems.firstIndex(where: { selectedURLs[columnIndex] == $0.url }) else {
            return .ignored
        }
        let nextIndex = currentIndex + offset
        guard columnItems.indices.contains(nextIndex) else { return .handled }
        select(columnItems[nextIndex], in: columnItems, columnIndex: columnIndex)
        return .handled
    }

    private func moveToParentColumn(from columnIndex: Int) -> KeyPress.Result {
        guard columnIndex > 0,
              let parentURL = selectedURLs[columnIndex - 1],
              columns.indices.contains(columnIndex - 1),
              let parent = columns[columnIndex - 1].first(where: { $0.url == parentURL }) else {
            return .ignored
        }
        select(parent, in: columns[columnIndex - 1], columnIndex: columnIndex - 1)
        return .handled
    }

    private func quickLookKeyPress(for item: FileItem) -> KeyPress.Result {
        guard selection.contains(item.id) else { return .ignored }
        quickLookURL = item.url
        return .handled
    }

    private func select(_ item: FileItem, in columnItems: [FileItem], columnIndex: Int) {
        let update = BrowserSelection.applying(
            itemID: item.id,
            orderedIDs: columnItems.map(\.id),
            currentSelection: selection,
            anchorID: selectionAnchors[columnIndex],
            modifiers: NSEvent.modifierFlags
        )
        selection = update.selectedIDs
        selectionAnchors[columnIndex] = update.anchorID
        selectedURLs = selectedURLs.filter { $0.key < columnIndex }
        selectedURLs[columnIndex] = item.url
        columns = Array(columns.prefix(columnIndex + 1))
    }

    private func prepareChildren(_ children: [FileItem], in directory: URL) async -> [FileItem] {
        let currentFilters = filters
        let currentSortKey = sortKey
        let ascending = sortAscending
        let currentGitStatus = FeatureFlags.gitEnabled ? gitStatus : nil
        let currentComments = FeatureFlags.commentsEnabled
            ? ((try? await CommentsStore.shared.commentedItemNames(in: directory)) ?? [])
            : []
        return await Task.detached(priority: .utility) {
            let filtered = FilterSetFiltering.apply(
                children,
                filters: currentFilters,
                gitStatus: currentGitStatus,
                commentedNames: currentComments
            )
            return FileSort.sorted(
                filtered,
                by: currentSortKey,
                ascending: ascending,
                gitStatus: currentGitStatus
            )
        }.value
    }

    private func resetColumns() {
        columns = [items]
        selectedURLs.removeAll()
        selectionAnchors.removeAll()
        selection.removeAll()
    }

    private func contextFolderURL(forColumn index: Int) -> URL? {
        index == 0 ? folderURL : selectedURLs[index - 1]
    }
}

#if DEBUG
#Preview {
    ColumnsContentView(items: PreviewFixtures.fileItems, selection: .constant([]))
        .frame(width: 720, height: 420)
        .environment(FolderColorStore.shared)
}
#endif
