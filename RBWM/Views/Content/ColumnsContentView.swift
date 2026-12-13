import AppKit
import SwiftUI

/// Miller-style column browser. Selection reveals folders; opening is a separate action.
struct ColumnsContentView: View {
    let items: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var folderURL: URL?
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    var showHidden = false
    var sortKey: SortKey = .name
    var sortAscending = true
    var filters = FilterSet()
    var gitStatus: GitStatus?

    @Environment(\.rbwmTextScale) private var textScale
    @State private var columns: [[FileItem]] = []
    @State private var selectedURLs: [Int: URL] = [:]
    @State private var selectionAnchors: [Int: FileItem.ID] = [:]
    @State private var hoveredItemID: FileItem.ID?
    @State private var quickLookURL: URL?
    private let fileSystem = FileSystemService()

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(column) { item in
                                columnRow(item, columnIndex: index, columnItems: column)
                            }
                        }
                        .padding(6)
                    }
                    .frame(width: 230 * cardSize.scale)
                    .background(Color.cardBackground.opacity(index.isMultiple(of: 2) ? 0.25 : 0.45))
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
        }
        .onAppear { columns = [items] }
        .onChange(of: items.map(\.id)) { _, _ in resetColumns() }
        .onChange(of: filters) { _, _ in resetColumns() }
        .onChange(of: sortKey) { _, _ in resetColumns() }
        .onChange(of: sortAscending) { _, _ in resetColumns() }
        .quickLookPreview($quickLookURL, in: items.map(\.url))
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

    private func columnRow(_ item: FileItem, columnIndex: Int, columnItems: [FileItem]) -> some View {
        let isSelected = selectedURLs[columnIndex] == item.url
        let isHovered = hoveredItemID == item.id
        return Button {
            select(item, in: columnItems, columnIndex: columnIndex)
            if item.isDirectory {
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
            } else {
                columns = Array(columns.prefix(columnIndex + 1))
            }
        } label: {
            HStack(spacing: 7) {
                SystemFileIcon(item: item, size: 16 * cardSize.scale)
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if item.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12 * textScale * cardSize.scale))
            .padding(.horizontal, 8)
            .padding(.vertical, 6 * cardSize.scale)
            .background(
                isSelected ? Color.cardSelected : isHovered ? Color.cardHover : Color.clear,
                in: RoundedRectangle(cornerRadius: cornerStyle.fileRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .onKeyPress(.space) { quickLookKeyPress(for: item) }
        .buttonStyle(.plain)
        .draggable(item.url)
        .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen(item) })
        .onHover { hovered in
            hoveredItemID = hovered ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
        .accessibilityHint(item.isDirectory ? "Select to browse this folder. Double-click to open it." : "Select to inspect. Double-click to open.")
        .contextMenu { FileItemContextMenu(item: item, onAction: onAction, onQuickLook: { quickLookURL = $0.url }) }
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
}
#endif
