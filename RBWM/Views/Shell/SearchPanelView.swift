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
    @State private var quickLookURL: URL?
    @State private var pinnedPaths = Set<String>()
    @State private var actionError: String?
    @State private var searchHistory: [SearchHistoryEntry] = []
    @FocusState private var fieldFocused: Bool
    @AppStorage("rbwm.mainFontFace") private var mainFontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @Environment(\.openWindow) private var openWindow
    private let showsHeader: Bool
    private let onOpenFolder: ((URL) -> Void)?
    private let browserTab: TabModel?

    init(initial: SearchWindow) {
        let searchModel = SearchModel(root: initial.root, query: initial.query)
        searchModel.scope = initial.naturalLanguage ? .global : initial.scope
        searchModel.naturalLanguage = initial.naturalLanguage
        searchModel.searchContents = initial.searchContents
        _model = State(initialValue: searchModel)
        showsHeader = true
        onOpenFolder = nil
        browserTab = nil
    }

    init(
        model: SearchModel,
        showsHeader: Bool = false,
        browserTab: TabModel? = nil,
        onOpenFolder: ((URL) -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.showsHeader = showsHeader
        self.onOpenFolder = onOpenFolder
        self.browserTab = browserTab
    }

    private var trimmedQuery: String {
        model.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selectedItems: [FileItem] {
        visibleResults.filter { model.selection.contains($0.id) }
    }

    private var visibleResults: [FileItem] {
        guard let browserTab else { return model.results }
        return FilterSetFiltering.apply(
            model.results,
            filters: browserTab.filters,
            gitEnabled: false,
            commentsEnabled: false
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
            } else {
                statusBar
            }
            if let browserTab {
                FilterBar(tab: browserTab, showsGitFilters: false, showsCommentFilters: false)
            }
            Divider()
            resultsTable
        }
        .frame(minWidth: showsHeader ? 520 : nil, minHeight: showsHeader ? 320 : nil)
        .rbwmAppearance()
        .tint(Color.themeAccent)
        .navigationTitle(showsHeader ? "Search" : "")
        .navigationSubtitle(showsHeader ? (model.isGlobal ? "This Mac" : displayName(model.root)) : "")
        .focusedValue(\.searchRootURL, model.root)
        .quickLookPreview($quickLookURL, in: visibleResults.map(\.url))
        .onReceive(NotificationCenter.default.publisher(for: .rbwmQuickLookSelected)) { notification in
            guard let request = notification.object as? QuickLookRequest,
                  let browserTab,
                  request.tabID == browserTab.id,
                  visibleResults.contains(where: { $0.url == request.url }) else { return }
            quickLookURL = request.url
        }
        .task(id: model.runKey(showHidden: showHidden)) {
            await runSearchAndRecord(showHidden: showHidden)
        }
        .task {
            if showsHeader { fieldFocused = true }
            await refreshPinnedItems()
            await refreshSearchHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreSearchHistoryChanged)) { _ in
            Task { await refreshSearchHistory() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStorePinnedItemsChanged)) { _ in
            Task { await refreshPinnedItems() }
        }
        .alert("Action Failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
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
                    .font(MainFontCatalog.font(faceName: mainFontFace, size: 20))
                    .focused($fieldFocused)
                    .accessibilityIdentifier("search.window.query")
                    .onSubmit { model.submit() }
                    .onExitCommand { model.query = "" }
                recentSearchesMenu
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
                scopePicker
                contentSearchToggle
                Spacer()
                if model.phase == .searching {
                    ProgressView().controlSize(.small)
                }
                Text(statusText)
                    .font(MainFontCatalog.font(faceName: mainFontFace, size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            scopePicker
            contentSearchToggle
            recentSearchesMenu
            if model.phase == .searching {
                ProgressView().controlSize(.small)
            }
            Text(statusText)
                .font(MainFontCatalog.font(faceName: mainFontFace, size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var scopePicker: some View {
        Picker("Search scope", selection: $model.scope) {
            Text("This Folder").tag(SearchScope.currentFolder)
            Text("Subfolders").tag(SearchScope.recursive)
            Text("This Mac").tag(SearchScope.global)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 258)
        .accessibilityLabel("Search scope")
        .accessibilityIdentifier("search.scope")
        .help("Choose whether to search this folder, its subfolders, or this Mac.")
    }

    private var contentSearchToggle: some View {
        Toggle("Contents", isOn: $model.searchContents)
            .controlSize(.small)
            .accessibilityLabel("Search file contents")
            .accessibilityIdentifier("search.contents")
            .help("Local searches read allow-listed UTF-8 text files up to 2 MiB. This Mac uses Spotlight's existing text index.")
    }

    private var recentSearchesMenu: some View {
        Menu {
            if searchHistory.isEmpty {
                Text("No recent searches")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(searchHistory) { entry in
                    Button {
                        applyRecentSearch(entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.query).lineLimit(1)
                            Text("\(entry.displayScope) · \(entry.displayRoot)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                Button("Clear Search History", role: .destructive) {
                    Task {
                        do {
                            try await SearchHistoryStore.shared.clear()
                            await refreshSearchHistory()
                        } catch {
                            actionError = error.localizedDescription
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(Color.textSecondary)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .accessibilityIdentifier("search.history")
        .accessibilityLabel("Recent Searches")
        .help("Reopen a recent search")
    }

    private func runSearchAndRecord(showHidden: Bool) async {
        let query = trimmedQuery
        let root = model.root
        let scope = model.scope
        let naturalLanguage = model.naturalLanguage
        let searchContents = model.searchContents
        await model.run(text: query, showHidden: showHidden)
        guard !Task.isCancelled, model.phase == .finished, !query.isEmpty else { return }
        do {
            try await SearchHistoryStore.shared.record(SearchHistoryEntry(
                query: query,
                root: root,
                scope: scope,
                naturalLanguage: naturalLanguage,
                searchContents: searchContents
            ))
            await refreshSearchHistory()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func refreshSearchHistory() async {
        do {
            try await SearchHistoryStore.shared.load()
            searchHistory = await SearchHistoryStore.shared.entries
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func applyRecentSearch(_ entry: SearchHistoryEntry) {
        guard entry.root.standardizedFileURL == model.root.standardizedFileURL else {
            openWindow(value: SearchWindow(
                root: entry.root,
                query: entry.query,
                scope: entry.scope,
                naturalLanguage: entry.naturalLanguage,
                searchContents: entry.searchContents
            ))
            return
        }
        model.query = entry.query
        model.scope = entry.scope
        model.naturalLanguage = entry.naturalLanguage
        model.searchContents = entry.searchContents
        model.submit()
        if showsHeader { fieldFocused = true }
    }

    private var prompt: String {
        model.isGlobal ? "Search this Mac" : "Search in \(displayName(model.root))"
    }

    private var statusText: String {
        let count = visibleResults.count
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
        Table(of: FileItem.self, selection: $model.selection) {
            TableColumn("Name") { item in
                HStack(spacing: 6) {
                    SystemFileIcon(item: item, size: 16)
                    if item.isDirectory,
                       let color = FolderColorStore.shared.color(for: item.url) {
                        Circle().fill(color.swatch).frame(width: 7, height: 7)
                    }
                    Text(item.name).lineLimit(1)
                }
            }
            .width(min: 160, ideal: 260)

            TableColumn("Location") { item in
                Text(locationText(for: item))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 260)

            TableColumn("Modified") { item in
                Text(item.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 140)

            TableColumn("Size") { item in
                Text(item.isDirectory ? "—" : item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 80)
        } rows: {
            ForEach(visibleResults) { item in
                TableRow(item).itemProvider { NSItemProvider(object: item.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            contextMenu(for: visibleResults.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            open(visibleResults.filter { ids.contains($0.id) })
        }
        .onKeyPress(.space) {
            guard !model.selection.isEmpty else { return .ignored }
            quickLookURL = selectedItems.first?.url
            return .handled
        }
        .onKeyPress(.return) {
            guard !model.selection.isEmpty else { return .ignored }
            open(selectedItems)
            return .handled
        }
        .onCopyCommand { selectedItems.map { NSItemProvider(object: $0.url as NSURL) } }
        .overlay { emptyState }
        .rbwmAnimate("\(visibleResults.count)|\(model.phase == .searching)", using: RBWMMotion.content)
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
            if items.count == 1, let item = items.first {
                let isPinned = pinnedPaths.contains(item.url.standardizedFileURL.path)
                Button(isPinned ? "Unpin" : "Pin me", systemImage: isPinned ? "pin.slash" : "pin") {
                    Task {
                        do {
                            try await PinnedStore.shared.setPinned(item.url, isPinned: !isPinned)
                            await refreshPinnedItems()
                        } catch {
                            actionError = error.localizedDescription
                        }
                    }
                }
            }
            if items.count == 1, let folder = items.first, folder.isDirectory {
                Button("Add to Favorites", systemImage: "star") {
                    Task {
                        do {
                            try await SidebarStore.shared.add(folder.url)
                        } catch {
                            actionError = error.localizedDescription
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

    private func refreshPinnedItems() async {
        do {
            let urls = try await PinnedStore.shared.pinnedURLs()
            pinnedPaths = Set(urls.map { $0.standardizedFileURL.path })
        } catch {
            actionError = error.localizedDescription
        }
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
