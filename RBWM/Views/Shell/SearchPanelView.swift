import AppKit
import QuickLook
import SwiftUI

/// Search window: a text box, a "Global" toggle, and the results.
///
/// By default it searches the folder that opened the window (and its subfolders). Turning on
/// "Global" searches the whole Mac with Spotlight instead. Searching starts as you type.
@MainActor
struct SearchPanelView: View {
    @State private var model: SearchModel
    @State private var selection = Set<FileItem.ID>()
    @State private var quickLookURL: URL?
    @FocusState private var fieldFocused: Bool
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @Environment(\.openWindow) private var openWindow

    // Static sort comparators to avoid Sendable issues with KeyPath literals
    private static let nameComparator = KeyPathComparator(\FileItem.name)
    private static let locationComparator = KeyPathComparator(\FileItem.searchSortLocation)
    private static let modifiedComparator = KeyPathComparator(\FileItem.searchSortModified)
    private static let sizeComparator = KeyPathComparator(\FileItem.searchSortSize)

    init(initial: SearchWindow) {
        _model = State(initialValue: SearchModel(root: initial.root, query: initial.query))
    }

    private struct RunKey: Equatable {
        var text: String
        var global: Bool
        var showHidden: Bool
        var submitCount: Int
    }

    private var trimmedQuery: String {
        model.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var runKey: RunKey {
        RunKey(text: trimmedQuery, global: model.isGlobal, showHidden: showHidden, submitCount: model.submitCount)
    }

    private var selectedItems: [FileItem] {
        model.results.filter { selection.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            resultsTable
        }
        .frame(minWidth: 520, minHeight: 320)
        .navigationTitle("Search")
        .navigationSubtitle(model.isGlobal ? "This Mac" : displayName(model.root))
        .focusedValue(\.searchRootURL, model.root)
        .quickLookPreview($quickLookURL, in: model.results.map(\.url))
        .task(id: runKey) {
            await model.run(text: trimmedQuery, global: model.isGlobal, showHidden: showHidden)
        }
        .task { fieldFocused = true }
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
                Toggle("Global", isOn: $model.isGlobal)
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
                    Image(nsImage: icon(for: item))
                        .resizable()
                        .frame(width: 16, height: 16)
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

    /// Type-based icons are cached by the system; only bundles (whose icon is their own) hit the disk.
    private func icon(for item: FileItem) -> NSImage {
        if item.isPackage { return NSWorkspace.shared.icon(forFile: item.url.path) }
        return NSWorkspace.shared.icon(for: item.contentType ?? (item.isDirectory ? .folder : .data))
    }

    private func locationText(for item: FileItem) -> String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    private func open(_ items: [FileItem]) {
        for item in items {
            if item.isDirectory {
                openWindow(value: FolderWindow(url: item.url))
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
