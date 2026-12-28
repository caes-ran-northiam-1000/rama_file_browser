import AppKit
import SwiftUI

/// Preview-centric presentation with a large selected-item preview and a lazy thumbnail filmstrip.
struct GalleryContentView: View {
    @AppStorage("rbwm.clipboard.cutState") private var cutClipboardState = ""
    let items: [FileItem]
    let tabID: UUID
    @Binding var selection: Set<FileItem.ID>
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
    @State private var selectionAnchorID: FileItem.ID?
    @State private var focusedSelectionID: FileItem.ID?
    @FocusState private var galleryFocused: Bool

    private var selectedItem: FileItem? {
        if let focusedSelectionID,
           selection.contains(focusedSelectionID),
           let focused = items.first(where: { $0.id == focusedSelectionID }) {
            return focused
        }
        return items.first(where: { selection.contains($0.id) }) ?? items.first
    }

    var body: some View {
        let dragSelection = FileDragSelection(
            selectedURLs: items.filter { selection.contains($0.id) }.map(\.url)
        )
        Group {
            if let selectedItem {
                HStack(spacing: 0) {
                    previewPane(for: selectedItem, dragSelection: dragSelection)
                        .transition(.opacity)
                    Divider()
                    filmstrip(using: dragSelection).frame(width: 190)
                }
                .rbwmAnimate(selectedItem.url, using: RBWMMotion.content)
            } else {
                ContentUnavailableView(
                    "Nothing to preview",
                    systemImage: "rectangle.stack",
                    description: Text("This location does not contain any items.")
                )
            }
        }
        .background(Color.clear)
        .focusable()
        .focused($galleryFocused)
        .accessibilityIdentifier("gallery.browser")
        .quickLookPreview($quickLookURL, in: items.map(\.url))
        .onAppear {
            if selection.isEmpty, let first = items.first {
                selection = [first.id]
            }
            let initial = items.first(where: { selection.contains($0.id) }) ?? items.first
            focusedSelectionID = initial?.id
            selectionAnchorID = initial?.id
        }
        .onChange(of: items.map(\.id)) { _, ids in
            guard !ids.isEmpty else {
                selection.removeAll()
                return
            }
            if !selection.contains(where: { ids.contains($0) }) {
                selection = [ids[0]]
            }
            let retainedFocus = items.first(where: { $0.id == focusedSelectionID && selection.contains($0.id) })
                ?? items.first(where: { selection.contains($0.id) })
            focusedSelectionID = retainedFocus?.id
            selectionAnchorID = retainedFocus?.id
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmQuickLookSelected)) { notification in
            guard let request = notification.object as? QuickLookRequest,
                  request.tabID == tabID,
                  items.contains(where: { $0.url == request.url }) else { return }
            quickLookURL = request.url
        }
        .contextMenu {
            if let folderURL {
                FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
            }
        }
        .onKeyPress(.leftArrow) { moveSelection(by: -1) }
        .onKeyPress(.rightArrow) { moveSelection(by: 1) }
        .onKeyPress(.escape) {
            guard !selection.isEmpty else { return .ignored }
            selection.removeAll()
            return .handled
        }
        .onKeyPress(.space) {
            guard let selectedItem else { return .ignored }
            quickLookURL = selectedItem.url
            return .handled
        }
        .onKeyPress(.return) {
            guard let selectedItem else { return .ignored }
            onOpen(selectedItem)
            return .handled
        }
    }

    private func previewPane(for item: FileItem, dragSelection: FileDragSelection) -> some View {
        VStack(spacing: 14) {
            previewArtwork(for: item, dragSelection: dragSelection)
            previewDetails(for: item)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contextMenu {
            FileItemContextMenu(
                item: item,
                onAction: onAction,
                onQuickLook: { quickLookURL = $0.url },
                isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path)
            )
        }
        .rbwmAnimate(item.url, using: RBWMMotion.content)
    }

    private func previewArtwork(for item: FileItem, dragSelection: FileDragSelection) -> some View {
        let payload = dragSelection.payload(for: item.url)
        return ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.cardBackground)
            if item.isDirectory {
                SystemFileIcon(item: item, size: 176)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ThumbnailView(item: item, size: 320)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            NativeFileDragHandle(urls: payload.urls)
                .padding(10)
        }
        .opacity(FileCutClipboard.contains(
            item.url,
            state: cutClipboardState,
            pasteboardChangeCount: NSPasteboard.general.changeCount
        ) ? 0.52 : 1)
        .accessibilityIdentifier("gallery.preview")
        .draggable(payload, preview: { FileDragPreview(urls: payload.urls) })
        .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory) { urls in
            onDrop(urls, item.url)
        }
    }

    private func previewDetails(for item: FileItem) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                if item.isDirectory, let color = folderColors.color(for: item.url) {
                    Circle().fill(color.swatch).frame(width: 9, height: 9)
                }
                Text(item.name)
                    .font(MainFontCatalog.font(faceName: fontFace, size: 16 * textScale, weight: .semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                if pinnedPaths.contains(item.url.standardizedFileURL.path) {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(Color.textSecondary)
                }
            }
            Text(metadata(for: item))
                .font(MainFontCatalog.font(faceName: fontFace, size: 11 * textScale))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(2)
            HStack(spacing: 10) {
                Button("Open") { onOpen(item) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("gallery.open")
                Button("Quick Look") { quickLookURL = item.url }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func filmstrip(using dragSelection: FileDragSelection) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(items) { item in
                    filmstripItem(item, dragSelection: dragSelection)
                }
            }
            .padding(10)
        }
        .scrollIndicators(.automatic)
        .accessibilityIdentifier("gallery.filmstrip")
    }

    // swiftlint:disable:next function_body_length
    private func filmstripItem(_ item: FileItem, dragSelection: FileDragSelection) -> some View {
        let isSelected = selection.contains(item.id)
        let payload = dragSelection.payload(for: item.url)
        return Button {
            let update = BrowserSelection.applying(
                itemID: item.id,
                orderedIDs: items.map(\.id),
                currentSelection: selection,
                anchorID: selectionAnchorID,
                modifiers: NSEvent.modifierFlags
            )
            selection = update.selectedIDs
            selectionAnchorID = update.anchorID
            focusedSelectionID = item.id
            galleryFocused = true
        } label: {
            VStack(spacing: 5) {
                Group {
                    if item.isDirectory {
                        SystemFileIcon(item: item, size: 60)
                    } else {
                        ThumbnailView(item: item, size: 74)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 78)
                Text(item.name)
                    .font(MainFontCatalog.font(faceName: fontFace, size: 10 * textScale))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.textPrimary)
            }
            .padding(7)
            .background(
                isSelected ? Color.cardSelected : Color.cardBackground.opacity(0.55),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.8) : Color.clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .rbwmAnimate(isSelected, using: RBWMMotion.selection)
        }
        .buttonStyle(.plain)
        .onTapGesture(count: 2) { onOpen(item) }
        .accessibilityLabel(item.name)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .opacity(FileCutClipboard.contains(
            item.url,
            state: cutClipboardState,
            pasteboardChangeCount: NSPasteboard.general.changeCount
        ) ? 0.52 : 1)
        .accessibilityIdentifier("gallery.item.\(item.id.hashValue)")
        .draggable(payload, preview: { FileDragPreview(urls: payload.urls) })
        .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory) { urls in
            onDrop(urls, item.url)
        }
        .contextMenu {
            FileItemContextMenu(
                item: item,
                onAction: onAction,
                onQuickLook: { quickLookURL = $0.url },
                isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path)
            )
        }
    }

    private func metadata(for item: FileItem) -> String {
        var values = [item.kind]
        if let size = item.size { values.append(ByteFormat.string(from: size)) }
        if let modified = item.modified {
            values.append(modified.formatted(date: .abbreviated, time: .shortened))
        }
        return values.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func moveSelection(by offset: Int) -> KeyPress.Result {
        guard let selectedItem,
              let index = items.firstIndex(where: { $0.id == selectedItem.id }) else { return .ignored }
        let next = index + offset
        guard items.indices.contains(next) else { return .handled }
        selection = [items[next].id]
        selectionAnchorID = items[next].id
        focusedSelectionID = items[next].id
        return .handled
    }
}

#if DEBUG
#Preview {
    GalleryContentView(
        items: PreviewFixtures.folderItems + PreviewFixtures.fileItems,
        tabID: UUID(),
        selection: .constant([])
    )
    .frame(width: 1000, height: 640)
    .environment(FolderColorStore.shared)
}
#endif
