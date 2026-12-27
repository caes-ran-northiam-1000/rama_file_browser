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
    @State private var selectedFacets: [String: Set<String>] = [:]
    @FocusState private var fieldFocused: Bool
    @AppStorage("rbwm.mainFontFace") private var mainFontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @AppStorage("rbwm.search.resultsLayout") private var resultsLayoutRaw = SearchResultLayout.list.rawValue
    @State private var sortOrder: SearchResultSort = .relevance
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

    private var filteredSourceResults: [FileItem] {
        guard let browserTab else { return model.results }
        return FilterSetFiltering.apply(
            model.results,
            filters: browserTab.filters,
            gitEnabled: false,
            commentsEnabled: false
        )
    }

    private var visibleResults: [FileItem] {
        let query = SearchQuery(
            text: trimmedQuery,
            scope: model.scope,
            root: model.scope == .global ? nil : model.root,
            naturalLanguage: model.naturalLanguage,
            searchContents: model.searchContents
        )
        let pinnedURLs = Set(pinnedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL })
        return SearchRankingService.rank(
            filteredSourceResults,
            for: query,
            pinnedURLs: pinnedURLs
        ).filter {
            SearchRankingService.matchesFacets($0, selected: selectedFacets)
        }
    }

    private var displayedResults: [FileItem] {
        switch sortOrder {
        case .relevance:
            visibleResults
        case .name:
            visibleResults.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .modified:
            visibleResults.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        case .size:
            visibleResults.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
        }
    }

    private var resultsLayout: SearchResultLayout {
        SearchResultLayout(rawValue: resultsLayoutRaw) ?? .list
    }

    private var availableFacets: [SearchFacet] {
        SearchRankingService.facets(for: filteredSourceResults).facets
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
                    .font(.caption.weight(.medium))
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
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.caption)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                }
                if selectedFacets.values.contains(where: { !$0.isEmpty }) {
                    Button("Clear all") { selectedFacets.removeAll() }
                        .font(.caption)
                        .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 34)
    }

    private func facetBinding(category: String, value: String) -> Binding<Bool> {
        Binding(
            get: { selectedFacets[category]?.contains(value) == true },
            set: { enabled in
                var values = selectedFacets[category] ?? []
                if enabled { values.insert(value) } else { values.remove(value) }
                selectedFacets[category] = values.isEmpty ? nil : values
            }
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
            selectedFacets.removeAll()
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
                    .submitLabel(.search)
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

    private var resultsToolbar: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(statusText.isEmpty ? "Ready to search" : statusText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                Text(model.isGlobal ? "Searching across this Mac" : "Searching in \(displayName(model.root))")
                    .font(.system(size: 10))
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
            ForEach(displayedResults) { item in
                TableRow(item).itemProvider { NSItemProvider(object: item.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            contextMenu(for: displayedResults.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            open(displayedResults.filter { ids.contains($0.id) })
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
        .rbwmAnimate("\(displayedResults.count)|\(model.phase == .searching)", using: RBWMMotion.content)
    }

    private var resultsGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 188), spacing: 12)], spacing: 12) {
                ForEach(displayedResults) { item in
                    searchResultCard(item)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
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
        .rbwmAnimate("\(displayedResults.count)|\(model.phase == .searching)", using: RBWMMotion.content)
    }

    private func searchResultCard(_ item: FileItem) -> some View {
        let isSelected = model.selection.contains(item.id)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(item.isDirectory ? Color.themeAccent.opacity(0.12) : Color.primary.opacity(0.055))
                    SystemFileIcon(item: item, size: 28)
                }
                .frame(width: 46, height: 46)
                Spacer()
                if pinnedPaths.contains(item.url.standardizedFileURL.path) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.themeAccent)
                        .padding(6)
                        .background(Color.themeAccent.opacity(0.1), in: Circle())
                }
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.themeAccent)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(locationText(for: item))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                HStack(spacing: 6) {
                    Text(item.isDirectory ? "Folder" : item.kind)
                    Spacer(minLength: 0)
                    Text(item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                    if !item.isDirectory, let size = item.size {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                }
                .font(.system(size: 9))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.cardSelected : Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.themeAccent.opacity(0.65) : Color.primary.opacity(0.07),
                    lineWidth: isSelected ? 1.3 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            select(item)
        }
        .onTapGesture(count: 2) {
            open([item])
        }
        .contextMenu {
            contextMenu(for: model.selection.contains(item.id) && !selectedItems.isEmpty ? selectedItems : [item])
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(item.isDirectory ? "folder" : item.kind), \(locationText(for: item))")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier("search.result.\(item.id)")
        .help("Click to select · Double-click to open")
        .draggable(item.url)
    }

    private func select(_ item: FileItem) {
        if NSEvent.modifierFlags.contains(.command) {
            if model.selection.contains(item.id) {
                model.selection.remove(item.id)
            } else {
                model.selection.insert(item.id)
            }
        } else {
            model.selection = [item.id]
        }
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
            Section("Open") {
                Button("Open") { open(items) }
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url))
                }
                Button("Quick Look", systemImage: "eye") { quickLookURL = items.first?.url }
            }
            if items.count == 1, let item = items.first {
                Section("Pin & Organize") {
                    let isPinned = pinnedPaths.contains(item.url.standardizedFileURL.path)
                    Button(isPinned ? "Unpin" : "Pin Me", systemImage: isPinned ? "pin.slash" : "pin") {
                        Task {
                            do {
                                try await PinnedStore.shared.setPinned(item.url, isPinned: !isPinned)
                                await refreshPinnedItems()
                            } catch {
                                actionError = error.localizedDescription
                            }
                        }
                    }
                    if item.isDirectory {
                        Button("Add to Favorites", systemImage: "star") {
                            Task {
                                do {
                                    try await SidebarStore.shared.add(item.url)
                                } catch {
                                    actionError = error.localizedDescription
                                }
                            }
                        }
                        Button("Search Inside This Folder", systemImage: "magnifyingglass") {
                            openWindow(value: SearchWindow(root: item.url, query: model.query))
                        }
                    }
                }
            }
            Section("Path") {
                Button("Copy Path", systemImage: "link") {
                    copyText(items.map(\.url.path).joined(separator: "\n"))
                }
            }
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
