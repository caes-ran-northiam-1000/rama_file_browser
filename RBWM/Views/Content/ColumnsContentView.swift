import SwiftUI

/// Miller-style column browser. Selecting a folder reveals its children in the next column.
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

    @Environment(\.rbwmTextScale) private var textScale
    @State private var columns: [[FileItem]] = []
    @State private var selectedURLs: [Int: URL] = [:]
    @State private var hoveredItemID: FileItem.ID?
    private let fileSystem = FileSystemService()

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(column) { item in
                                columnRow(item, columnIndex: index)
                            }
                        }
                        .padding(6)
                    }
                    .frame(width: 230 * cardSize.scale)
                    .background(Color.cardBackground.opacity(index.isMultiple(of: 2) ? 0.25 : 0.45))
                    .background(Color.clear.contentShape(Rectangle()))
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
        .onChange(of: items.map(\.id)) { _, _ in
            columns = [items]
            selectedURLs.removeAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFolderContentsChanged)) { notification in
            guard let changedURL = notification.object as? URL,
                  let columnIndex = columns.indices.first(where: { contextFolderURL(forColumn: $0) == changedURL }),
                  columnIndex > 0 else { return }
            Task {
                do {
                    let children = try await fileSystem.list(changedURL, showHidden: showHidden)
                    let sortedChildren = await Task.detached(priority: .utility) {
                        FileSort.sorted(children, by: .name, ascending: true)
                    }.value
                    guard columns.indices.contains(columnIndex),
                          contextFolderURL(forColumn: columnIndex) == changedURL else { return }
                    columns[columnIndex] = sortedChildren
                } catch {
                    columns = Array(columns.prefix(columnIndex + 1))
                }
            }
        }
    }

    private func columnRow(_ item: FileItem, columnIndex: Int) -> some View {
        let isSelected = selectedURLs[columnIndex] == item.url
        let isHovered = hoveredItemID == item.id
        return Button {
            selectedURLs = selectedURLs.filter { $0.key < columnIndex }
            selectedURLs[columnIndex] = item.url
            selection = [item.id]
            if item.isDirectory {
                Task {
                    do {
                        let children = try await fileSystem.list(item.url, showHidden: showHidden)
                        let sortedChildren = await Task.detached(priority: .utility) {
                            FileSort.sorted(children, by: .name, ascending: true)
                        }.value
                        guard selectedURLs[columnIndex] == item.url else { return }
                        columns = Array(columns.prefix(columnIndex + 1)) + [sortedChildren]
                    } catch {
                        columns = Array(columns.prefix(columnIndex + 1))
                    }
                }
            } else {
                columns = Array(columns.prefix(columnIndex + 1))
                onOpen(item)
            }
        } label: {
            HStack(spacing: 7) {
                FileGlyph(
                    glyph: item.isDirectory ? FileGlyphMapping.folder : FileGlyphMapping.glyph(for: item.contentType),
                    size: 16 * cardSize.scale
                )
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if item.isDirectory { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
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
        .buttonStyle(.plain)
        .onHover { hovered in
            hoveredItemID = hovered ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
        .contextMenu { FileItemContextMenu(item: item, onAction: onAction) }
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
