import AppKit
import QuickLook
import SwiftUI

/// Search results shared by the standalone search window and the main browser panel.
///
/// By default it searches the folder that opened the window (and its subfolders). Turning on
/// "Global" searches the whole Mac with Spotlight instead. Searching starts as you type.
@MainActor
struct SearchPanelView: View {
    @State private var model: SearchModel
    @State private var selection = Set<FileItem.ID>()
    @State private var quickLookURL: URL?
    @State private var favoriteMessage: String?
    @FocusState private var fieldFocused: Bool
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @Environment(\.openWindow) private var openWindow
    private let showsHeader: Bool
    private let onOpenFolder: ((URL) -> Void)?

    // Static sort comparators to avoid Sendable issues with KeyPath literals
    private static let nameComparator = KeyPathComparator(\FileItem.name)
    private static let locationComparator = KeyPathComparator(\FileItem.searchSortLocation)
    private static let modifiedComparator = KeyPathComparator(\FileItem.searchSortModified)
    private static let sizeComparator = KeyPathComparator(\FileItem.searchSortSize)

    init(initial: SearchWindow) {
        _model = State(initialValue: SearchModel(root: initial.root, query: initial.query))
        showsHeader = true
        onOpenFolder = nil
    }

    init(
        model: SearchModel,
        showsHeader: Bool = false,
        onOpenFolder: ((URL) -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.showsHeader = showsHeader
        self.onOpenFolder = onOpenFolder
    }

    private var trimmedQuery: String {
        model.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selectedItems: [FileItem] {
        model.results.filter { selection.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
            } else {
                statusBar
            }
            Divider()
            resultsTable
        }
        .frame(minWidth: showsHeader ? 520 : nil, minHeight: showsHeader ? 320 : nil)
        .navigationTitle(showsHeader ? "Search" : "")
        .navigationSubtitle(showsHeader ? (model.isGlobal ? "This Mac" : displayName(model.root)) : "")
        .focusedValue(\.searchRootURL, model.root)
        .quickLookPreview($quickLookURL, in: model.results.map(\.url))
        .task(id: model.runKey(showHidden: showHidden)) {
            await model.run(text: trimmedQuery, showHidden: showHidden)
        }
        .task {
            if showsHeader { fieldFocused = true }
        }
        .alert("Favorites", isPresented: Binding(
            get: { favoriteMessage != nil },
            set: { if !$0 { favoriteMessage = nil } }
        )) {
            Button("OK", role: .cancel) { favoriteMessage = nil }
        } message: {
            Text(favoriteMessage ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search", text: $model.query, prompt: Text(prompt))
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($fieldFocused)
                    .onSubmit { model.submit() }
                    .onExitCommand { model.query = "" }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        fieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Toggle("Global", isOn: Binding(
                    get: { model.isGlobal },
                    set: { model.isGlobal = $0 }
                ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Search this whole Mac with Spotlight instead of only this folder")
                Spacer()
                if model.phase == .searching {
                    ProgressView().controlSize(.small)
                }
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.phase == .searching {
                ProgressView().controlSize(.small)
            }
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Text(model.isGlobal ? "This Mac" : displayName(model.root))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var prompt: String {
        model.isGlobal ? "Search this Mac" : "Search in \(displayName(model.root))"
    }

    private var statusText: String {
        let count = model.results.count
        switch model.phase {
        case .idle:
            return ""
        case .searching:
            return count == 0 ? "Searching…" : "\(count.formatted()) found…"
        case .finished:
            if model.isTruncated { return "First \(count.formatted()) results" }
            return count == 1 ? "1 result" : "\(count.formatted()) results"
        case .failed(let message):
            return message
        }
    }

    // MARK: Results

    private var resultsTable: some View {
        Table(of: FileItem.self, selection: $selection, sortOrder: Binding(
            get: { model.sortOrder },
            set: { model.resort($0) }
        )) {
            TableColumn("Name", sortUsing: Self.nameComparator) { item in
                HStack(spacing: 6) {
                    SystemFileIcon(item: item, size: 16)
                    Text(item.name).lineLimit(1)
                }
            }
            .width(min: 160, ideal: 260)

            TableColumn("Location", sortUsing: Self.locationComparator) { item in
                Text(locationText(for: item))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 260)

            TableColumn("Modified", sortUsing: Self.modifiedComparator) { item in
                Text(item.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 140)

            TableColumn("Size", sortUsing: Self.sizeComparator) { item in
                Text(item.isDirectory ? "—" : item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 80)
        } rows: {
            ForEach(model.results) { item in
                TableRow(item).itemProvider { NSItemProvider(object: item.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            contextMenu(for: model.results.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            open(model.results.filter { ids.contains($0.id) })
        }
        .onKeyPress(.space) {
            guard !selection.isEmpty else { return .ignored }
            quickLookURL = selectedItems.first?.url
            return .handled
        }
        .onKeyPress(.return) {
            guard !selection.isEmpty else { return .ignored }
            open(selectedItems)
            return .handled
        }
        .onCopyCommand { selectedItems.map { NSItemProvider(object: $0.url as NSURL) } }
        .overlay { emptyState }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.results.isEmpty {
            switch model.phase {
            case .idle:
                ContentUnavailableView(
                    "Search",
                    systemImage: "magnifyingglass",
                    description: Text(model.isGlobal
                                      ? "Type to search this Mac."
                                      : "Type to search \(displayName(model.root)) and its subfolders.")
                )
            case .searching:
                EmptyView()
            case .finished:
                ContentUnavailableView.search(text: trimmedQuery)
            case .failed(let message):
                ContentUnavailableView(
                    "Search Failed",
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            }
        }
    }

    // MARK: Context menu

    @ViewBuilder
    private func contextMenu(for items: [FileItem]) -> some View {
        if !items.isEmpty {
            Button("Open") { open(items) }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }
            Button("Quick Look") { quickLookURL = items.first?.url }
            if items.count == 1, let folder = items.first, folder.isDirectory {
                Button("Add to Favorites", systemImage: "star") {
                    Task {
                        do {
                            try await SidebarStore.shared.add(folder.url)
                        } catch {
                            favoriteMessage = error.localizedDescription
                        }
                    }
                }
                Button("Search Inside This Folder") {
                    openWindow(value: SearchWindow(root: folder.url, query: model.query))
                }
            }
            Divider()
            Button("Copy Path") { copyText(items.map(\.url.path).joined(separator: "\n")) }
        }
    }

    // MARK: Helpers

    private func displayName(_ url: URL) -> String {
        url.path == "/" ? "Computer" : url.lastPathComponent
    }

    private func locationText(for item: FileItem) -> String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    private func open(_ items: [FileItem]) {
        for item in items {
            if item.isDirectory {
                if let onOpenFolder {
                    onOpenFolder(item.url)
                } else {
                    openWindow(value: FolderWindow(url: item.url))
                }
            } else {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    private func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
