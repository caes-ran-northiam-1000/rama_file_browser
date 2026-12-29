import AppKit
import QuickLook
import SwiftUI

/// Search results shared by the standalone search window and the main browser panel.
///
/// By default it searches the folder that opened the window (and its subfolders). Turning on
/// "Global" searches the whole Mac with Spotlight instead. Searching starts as you type.
private struct SearchPresentation: Sendable {
    let filteredSourceResults: [FileItem]
    let visibleResults: [FileItem]
    let displayedResults: [FileItem]
    let facets: [SearchFacet]

    static let empty = SearchPresentation(
        filteredSourceResults: [],
        visibleResults: [],
        displayedResults: [],
        facets: []
    )
}

private struct SearchPresentationInput: Sendable {
    let items: [FileItem]
    let query: SearchQuery
    let pinnedPaths: Set<String>
    let selectedFacets: [String: Set<String>]
    let sortOrder: SearchResultSort
    let filters: FilterSet
}

private struct SearchPresentationKey: Equatable {
    let resultsRevision: Int
    let text: String
    let scope: SearchScope
    let naturalLanguage: Bool
    let searchContents: Bool
    let pinnedPaths: Set<String>
    let selectedFacets: [String: Set<String>]
    let sortOrder: SearchResultSort
    let filters: FilterSet
}

private enum SearchPresentationBuilder {
    static func build(_ input: SearchPresentationInput) -> SearchPresentation? {
        guard !Task.isCancelled else { return nil }
        let filtered = FilterSetFiltering.apply(
            input.items,
            filters: input.filters,
            gitEnabled: false,
            commentsEnabled: false
        )
        guard !Task.isCancelled else { return nil }

        let pinnedURLs = Set(input.pinnedPaths.map {
            URL(fileURLWithPath: $0).standardizedFileURL
        })
        let ranked = SearchRankingService.rank(
            filtered,
            for: input.query,
            pinnedURLs: pinnedURLs
        )
        let visible = ranked.filter {
            SearchRankingService.matchesFacets($0, selected: input.selectedFacets)
        }
        guard !Task.isCancelled else { return nil }

        let displayed: [FileItem]
        switch input.sortOrder {
        case .relevance:
            displayed = visible
        case .name:
            displayed = visible.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        case .modified:
            displayed = visible.sorted {
                ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast)
            }
        case .size:
            displayed = visible.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
        }

        return SearchPresentation(
            filteredSourceResults: filtered,
            visibleResults: visible,
            displayedResults: displayed,
            facets: SearchRankingService.facets(for: filtered).facets
        )
    }
}

@MainActor
struct SearchPanelView: View {
    @State private var model: SearchModel
    @State private var presentation = SearchPresentation.empty
    @State private var quickLookURL: URL?
    @State private var pinnedPaths = Set<String>()
    @State private var actionError: String?
    @State private var searchHistory: [SearchHistoryEntry] = []
    @State private var selectedFacets: [String: Set<String>] = [:]
    @FocusState private var fieldFocused: Bool
    @AppStorage("rbwm.mainFontFace") private var mainFontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @AppStorage("rbwm.clipboard.cutState") private var cutClipboardState = ""
    @AppStorage("rbwm.search.resultsLayout") private var resultsLayoutRaw = SearchResultLayout.list.rawValue
    private var resultsLayout: SearchResultLayout {
        SearchResultLayout(rawValue: resultsLayoutRaw) ?? .list
    }
    @State private var sortOrder: SearchResultSort = .relevance
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    private let showsHeader: Bool
    private let onOpenFolder: ((URL) -> Void)?
    private let onDrop: (([URL], URL) -> Void)?
    private let onSearchInsideFolder: ((URL, String, Bool) -> Void)?
    private let onClose: (() -> Void)?
    private let browserTab: TabModel?

    init(initial: SearchWindow) {
        let searchModel = SearchModel(root: initial.root, query: initial.query)
        searchModel.scope = initial.naturalLanguage ? .global : initial.scope
        searchModel.naturalLanguage = initial.naturalLanguage
        searchModel.searchContents = initial.searchContents
        _model = State(initialValue: searchModel)
        showsHeader = true
        onOpenFolder = nil
        onDrop = nil
        onSearchInsideFolder = nil
        onClose = nil
        browserTab = nil
    }

    init(
        model: SearchModel,
        showsHeader: Bool = false,
        browserTab: TabModel? = nil,
        onDrop: (([URL], URL) -> Void)? = nil,
        onOpenFolder: ((URL) -> Void)? = nil,
        onSearchInsideFolder: ((URL, String, Bool) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.showsHeader = showsHeader
        self.onOpenFolder = onOpenFolder
        self.onDrop = onDrop
        self.onSearchInsideFolder = onSearchInsideFolder
        self.onClose = onClose
        self.browserTab = browserTab
    }

    private var trimmedQuery: String {
        model.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selectedItems: [FileItem] {
        visibleResults.filter { model.selection.contains($0.id) }
    }

    private var filteredSourceResults: [FileItem] {
        presentation.filteredSourceResults
    }

    private var visibleResults: [FileItem] {
        presentation.visibleResults
    }

    private var displayedResults: [FileItem] {
        presentation.displayedResults
    }

    private var availableFacets: [SearchFacet] {
        presentation.facets
    }

    private var presentationKey: SearchPresentationKey {
        SearchPresentationKey(
            resultsRevision: model.resultsRevision,
            text: trimmedQuery,
            scope: model.scope,
            naturalLanguage: model.naturalLanguage,
            searchContents: model.searchContents,
            pinnedPaths: pinnedPaths,
            selectedFacets: selectedFacets,
            sortOrder: sortOrder,
            filters: browserTab?.filters ?? FilterSet()
        )
    }

    private var facetCategories: [String] {
        ["Type", "Folder", "Modified", "Tag"].filter { category in
            availableFacets.contains { $0.category == category }
        }
    }

    private var facetBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("Refine", systemImage: "line.3.horizontal.decrease")
                    .rbwmFont(size: 12, weight: .medium)
                    .foregroundStyle(Color.textSecondary)
                ForEach(facetCategories, id: \.self) { category in
                    Menu {
                        ForEach(availableFacets.filter { $0.category == category }) { facet in
                            Toggle(
                                facet.value + " (" + facet.count.formatted() + ")",
                                isOn: facetBinding(category: category, value: facet.value)
                            )
                        }
                        Divider()
                        Button("Clear " + category) {
                            selectedFacets.removeValue(forKey: category)
                        }
                        .disabled(selectedFacets[category]?.isEmpty != false)
                    } label: {
                        HStack(spacing: 4) {
                            Text(category)
                            if let selected = selectedFacets[category], !selected.isEmpty {
                                Text(selected.count.formatted()).monospacedDigit()
                            }
                            Image(systemName: "chevron.down").rbwmFont(size: 11)
                        }
                        .rbwmFont(size: 12)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                }
                if selectedFacets.values.contains(where: { !$0.isEmpty }) {
                    Button("Clear all") { selectedFacets.removeAll() }
                        .rbwmFont(size: 12)
                        .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 34)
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
            resultsToolbar
            if !model.results.isEmpty { facetBar }
            Divider()
            Group {
                if resultsLayout == .grid {
                    resultsGrid
                } else {
                    resultsTable
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { emptyState }
        }
        .frame(minWidth: showsHeader ? 760 : nil, minHeight: showsHeader ? 480 : nil)
        .rbwmAppearance()
        .tint(Color.themeAccent)
        .navigationTitle(showsHeader ? "Search" : "")
        .navigationSubtitle(showsHeader ? (model.isGlobal ? "This Mac" : SearchPanelPathFormatter.displayName(for: model.root)) : "")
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
            selectedFacets.removeAll()
            await runSearchAndRecord(showHidden: showHidden)
        }
        .task(id: presentationKey) {
            let key = presentationKey
            let input = SearchPresentationInput(
                items: model.results,
                query: SearchQuery(
                    text: trimmedQuery,
                    scope: model.scope,
                    root: model.scope == .global ? nil : model.root,
                    naturalLanguage: model.naturalLanguage,
                    searchContents: model.searchContents
                ),
                pinnedPaths: pinnedPaths,
                selectedFacets: selectedFacets,
                sortOrder: sortOrder,
                filters: browserTab?.filters ?? FilterSet()
            )
            do {
                try await Task.sleep(for: .milliseconds(35))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                SearchPresentationBuilder.build(input)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, key == presentationKey, let result else { return }
            presentation = result
        }
        .task {
            if showsHeader || browserTab != nil { fieldFocused = true }
            await refreshPinnedItems()
            await refreshSearchHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreSearchHistoryChanged)) { _ in
            Task { await refreshSearchHistory() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStorePinnedItemsChanged)) { _ in
            Task { await refreshPinnedItems() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusInlineSearch)) { notification in
            guard !showsHeader,
                  let requestedTabID = notification.object as? UUID,
                  requestedTabID == browserTab?.id else { return }
            fieldFocused = true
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
                    .submitLabel(.search)
                    .focused($fieldFocused)
                    .focusedValue(\.isTextInputFocused, fieldFocused ? true : nil)
                    .accessibilityIdentifier("search.window.query")
                    .onKeyPress(.upArrow) { moveSelection(by: -1) }
                    .onKeyPress(.downArrow) { moveSelection(by: 1) }
                    .onSubmit {
                        if model.selection.isEmpty { model.submit() } else { open(selectedItems) }
                    }
                    .onExitCommand {
                        model.query = ""
                        if !showsHeader { onClose?() }
                    }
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

    private var resultsToolbar: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(statusText.isEmpty ? "Ready to search" : statusText)
                    .rbwmFont(size: 11, weight: .semibold)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                Text(model.isGlobal ? "Searching across this Mac" : "Searching in \(SearchPanelPathFormatter.displayName(for: model.root))")
                    .rbwmFont(size: 10)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)

            if !selectedItems.isEmpty {
                Button {
                    open(selectedItems)
                } label: {
                    Label("Open", systemImage: "arrow.up.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("search.openSelected")

                Menu {
                    Button("Copy Paths") {
                        copyText(selectedItems.map(\.url.path).joined(separator: "\n"))
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(selectedItems.map(\.url))
                    }
                    Divider()
                    Button("Clear Selection") { model.selection.removeAll() }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 26, height: 24)
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Selected result actions")
            }

            Picker("Sort results", selection: $sortOrder) {
                ForEach(SearchResultSort.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .frame(width: 130)
            .controlSize(.small)
            .accessibilityIdentifier("search.sort")

            Picker("Results layout", selection: $resultsLayoutRaw) {
                Label("List", systemImage: "list.bullet").tag(SearchResultLayout.list.rawValue)
                Label("Grid", systemImage: "square.grid.2x2").tag(SearchResultLayout.grid.rawValue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 82)
            .controlSize(.small)
            .accessibilityLabel("Results layout")
            .accessibilityIdentifier("search.layout")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.025))
    }

    private var statusBar: some View {
        InlineSearchBar(
            query: $model.query,
            fieldFocused: $fieldFocused,
            fontFace: mainFontFace,
            prompt: prompt,
            statusText: statusText,
            isSearching: model.phase == .searching,
            onSubmit: {
                if model.selection.isEmpty {
                    model.submit()
                } else {
                    open(selectedItems)
                }
            },
            onMoveSelection: { moveSelection(by: $0) },
            onClose: { onClose?() },
            scopePicker: { scopePicker },
            contentSearchToggle: { contentSearchToggle },
            recentSearchesMenu: { recentSearchesMenu }
        )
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
        .frame(width: showsHeader ? 310 : 258)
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
                                .rbwmFont(size: 12)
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

    private var prompt: String {
        model.isGlobal ? "Search this Mac" : "Search in \(SearchPanelPathFormatter.displayName(for: model.root))"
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
        let sortedResults = displayedResults
        let dragSelection = FileDragSelection(
            selectedURLs: sortedResults.filter { model.selection.contains($0.id) }.map(\.url)
        )
        return Table(of: FileItem.self, selection: $model.selection) {
            TableColumn("Name") { item in
                let payload = dragSelection.payload(for: item.url)
                HStack(spacing: 6) {
                    SystemFileIcon(item: item, size: 16)
                    if item.isDirectory,
                       let color = FolderColorStore.shared.color(for: item.url) {
                        Circle().fill(color.swatch).frame(width: 7, height: 7)
                    }
                    Text(item.name).lineLimit(1)
                }
                .opacity(FileCutClipboard.contains(
                    item.url,
                    state: cutClipboardState,
                    pasteboardChangeCount: NSPasteboard.general.changeCount
                ) ? 0.52 : 1)
                .draggable(payload, preview: { FileDragPreview(urls: payload.urls) })
                .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory && onDrop != nil) { urls in
                    onDrop?(urls, item.url)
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
            ForEach(sortedResults) { item in
                TableRow(item)
            }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            contextMenu(for: sortedResults.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            open(sortedResults.filter { ids.contains($0.id) })
        }
        .onKeyPress(.space) {
            guard !model.selection.isEmpty else { return .ignored }
            quickLookURL = selectedItems.first?.url
            return .handled
        }
        .onKeyPress(.upArrow) { moveSelection(by: -1) }
        .onKeyPress(.downArrow) { moveSelection(by: 1) }
        .onKeyPress(.escape) {
            guard !model.selection.isEmpty else { return .ignored }
            model.selection.removeAll()
            return .handled
        }
        .onKeyPress(.return) {
            guard !model.selection.isEmpty else { return .ignored }
            open(selectedItems)
            return .handled
        }
        .onCopyCommand { selectedItems.map { NSItemProvider(object: $0.url as NSURL) } }
        .rbwmAnimate("\(sortedResults.count)|\(model.phase == .searching)", using: RBWMMotion.content)
    }

    private var resultsGrid: some View {
        return SearchResultsGrid(
            results: displayedResults,
            selection: $model.selection,
            pinnedPaths: pinnedPaths,
            onDrop: onDrop,
            onOpen: { open([$0]) },
            menuContent: { items in contextMenu(for: items) }
        )
        .onKeyPress(.space) {
            guard !model.selection.isEmpty else { return .ignored }
            quickLookURL = selectedItems.first?.url
            return .handled
        }
        .onKeyPress(.upArrow) { moveSelection(by: -1) }
        .onKeyPress(.downArrow) { moveSelection(by: 1) }
        .onKeyPress(.return) {
            guard !model.selection.isEmpty else { return .ignored }
            open(selectedItems)
            return .handled
        }
        .onCopyCommand { selectedItems.map { NSItemProvider(object: $0.url as NSURL) } }
        .rbwmAnimate("\(displayedResults.count)|\(model.phase == .searching)", using: RBWMMotion.content)
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.results.isEmpty, visibleResults.isEmpty, selectedFacets.values.contains(where: { !$0.isEmpty }) {
            ContentUnavailableView(
                "No results match these facets",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("Clear one or more refinements to broaden the results.")
            )
        } else if model.results.isEmpty {
            switch model.phase {
            case .idle:
                ContentUnavailableView(
                    "Search",
                    systemImage: "magnifyingglass",
                    description: Text(model.isGlobal
                                      ? "Type to search this Mac."
                                      : "Type to search \(SearchPanelPathFormatter.displayName(for: model.root)) and its subfolders.")
                )
            case .searching:
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Searching…").rbwmFont(size: 12).foregroundStyle(.secondary)
                }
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
            Section("Open") {
                Button("Open") { open(items) }
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url))
                }
                Button("Quick Look", systemImage: "eye") { quickLookURL = items.first?.url }
            }
            if items.count == 1, let item = items.first {
                organizeContextMenu(for: item)
            }
            Section("Path") {
                Button("Copy Path", systemImage: "link") {
                    copyText(items.map(\.url.path).joined(separator: "\n"))
                }
            }
        }
    }

    @ViewBuilder
    private func organizeContextMenu(for item: FileItem) -> some View {
        Section("Pin & Organize") {
            let isPinned = pinnedPaths.contains(item.url.standardizedFileURL.path)
            Button(isPinned ? "Unpin" : "Pin Me", systemImage: isPinned ? "pin.slash" : "pin") {
                updatePinnedItem(item, isPinned: !isPinned)
            }
            if item.isDirectory {
                Button("Add to Favorites", systemImage: "star") {
                    addFavorite(item)
                }
                Button("Search Inside This Folder", systemImage: "magnifyingglass") {
                    if let onSearchInsideFolder {
                        onSearchInsideFolder(item.url, model.query, model.searchContents)
                    } else {
                        openWindow(value: SearchWindow(root: item.url, query: model.query))
                    }
                }
            }
        }
    }

    private func updatePinnedItem(_ item: FileItem, isPinned: Bool) {
        Task {
            do {
                let existing = try await PinnedStore.shared.pinnedURLs()
                let wasPinned = existing.contains {
                    $0.standardizedFileURL == item.url.standardizedFileURL
                }
                try await PinnedStore.shared.setPinned(item.url, isPinned: isPinned)
                if wasPinned != isPinned {
                    FileUndoCoordinator.shared.register(
                        pinnedItemUndoCommand(item.url, currentStateIsPinned: isPinned),
                        with: undoManager
                    )
                }
                await refreshPinnedItems()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func addFavorite(_ item: FileItem) {
        Task {
            do {
                let didAdd = try await SidebarStore.shared.add(item.url)
                if didAdd {
                    FileUndoCoordinator.shared.register(
                        sidebarFavoriteUndoCommand(item.url, currentStateIsAdded: true),
                        with: undoManager
                    )
                }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

}

private extension SearchPanelView {
    // MARK: Helpers

    func moveSelection(by offset: Int) -> KeyPress.Result {
        guard !displayedResults.isEmpty else { return .ignored }
        let currentIndex = displayedResults.firstIndex { model.selection.contains($0.id) }
        let nextIndex = currentIndex.map { $0 + offset } ?? (offset >= 0 ? 0 : displayedResults.count - 1)
        guard displayedResults.indices.contains(nextIndex) else { return .handled }
        model.selection = [displayedResults[nextIndex].id]
        return .handled
    }

    func refreshPinnedItems() async {
        do {
            let urls = try await PinnedStore.shared.pinnedURLs()
            pinnedPaths = Set(urls.map { $0.standardizedFileURL.path })
        } catch {
            actionError = error.localizedDescription
        }
    }

    func locationText(for item: FileItem) -> String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    func open(_ items: [FileItem]) {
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

    func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func facetBinding(category: String, value: String) -> Binding<Bool> {
        Binding(
            get: { selectedFacets[category]?.contains(value) == true },
            set: { enabled in
                var values = selectedFacets[category] ?? []
                if enabled { values.insert(value) } else { values.remove(value) }
                selectedFacets[category] = values.isEmpty ? nil : values
            }
        )
    }

    func runSearchAndRecord(showHidden: Bool) async {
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

    func refreshSearchHistory() async {
        do {
            try await SearchHistoryStore.shared.load()
            searchHistory = await SearchHistoryStore.shared.entries
        } catch {
            actionError = error.localizedDescription
        }
    }

    func applyRecentSearch(_ entry: SearchHistoryEntry) {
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
}
