import SwiftUI

/// Navigation, view, sort, search and panel controls.
struct BrowserToolbar: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    let onUp: () -> Void
    let onHome: () -> Void
    let onRefresh: () -> Void
    let onSearch: (String, SearchScope, Bool) -> Void
    let onSaveSearch: (String) -> Void
    let onFindDuplicates: () -> Void
    let onOpenFolderInTerminal: () -> Void
    let duplicateScanRunning: Bool
    let onNewFolder: () -> Void

    @State private var searchText = ""
    @State private var searchScope: SearchScope = .recursive
    @State private var naturalLanguageSearch = false
    @State private var isSearchExpanded = false
    @State private var savedSearchName = ""
    @State private var showingSaveSearchPrompt = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 9) {
            toolButton("sidebar.left", label: "Toggle sidebar") { window.showSidebar.toggle() }
            Button {
                window.showViewOptions.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("View options")
            .popover(isPresented: $window.showViewOptions, arrowEdge: .bottom) {
                ViewOptionsPopover(window: window)
            }
            SettingsLink {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            Divider().frame(height: 16)
            toolButton("chevron.left", label: "Back") { tab.goBack() }
                .disabled(tab.backStack.isEmpty)
            toolButton("chevron.right", label: "Forward") { tab.goForward() }
                .disabled(tab.forwardStack.isEmpty)
            toolButton("arrow.up", label: "Enclosing folder", action: onUp)
            toolButton("house", label: "Home", action: onHome)
            toolButton("arrow.clockwise", label: "Refresh", action: onRefresh)
            toolButton("folder.badge.plus", label: "New folder", action: onNewFolder)
            if canScanForDuplicates {
                toolButton(
                    duplicateScanRunning ? "hourglass" : "doc.on.doc",
                    label: duplicateScanRunning ? "Scanning for Duplicates" : "Find Duplicates",
                    action: onFindDuplicates
                )
                .disabled(duplicateScanRunning)
            }
            Button(action: onOpenFolderInTerminal) {
                Text("T")
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .frame(minWidth: 20, minHeight: 20)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Open folder in Terminal")
            .help("Open folder in Terminal")
            toolButton(
                window.showHidden ? "eye.slash" : "eye",
                label: window.showHidden ? "Hide hidden files" : "Show hidden files"
            ) {
                window.showHidden.toggle()
            }
            Spacer(minLength: 5)
            if FeatureFlags.commentsEnabled {
                panelToggle("bubble.left", label: "Comments", panel: .comments)
            }
            if FeatureFlags.gitEnabled {
                panelToggle("arrow.triangle.branch", label: "Git", panel: .git)
            }
            panelToggle("info.circle", label: "Get Info", panel: .info)
            if FeatureFlags.terminalEnabled {
                toolButton("terminal", label: "Terminal drawer") { window.terminalOpen.toggle() }
            }
            toolButton("bolt", label: "Quick Actions") { window.quickActionsOpen.toggle() }
            viewModePicker
            sortMenu
            if FeatureFlags.searchEnabled {
                searchControl
                if canSaveCurrentSearch {
                    toolButton("bookmark", label: "Save as Smart Folder") {
                        savedSearchName = searchText
                        showingSaveSearchPrompt = true
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusSearch)) { _ in openSearch() }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusNaturalSearch)) { _ in
            searchScope = .global
            naturalLanguageSearch = true
            openSearch()
        }
        .onChange(of: isSearchExpanded) { _, expanded in
            searchFocused = expanded
        }
        .onChange(of: tab.location) { _, location in
            updateSearchFields(for: location)
        }
        .onAppear {
            updateSearchFields(for: tab.location)
        }
        .alert("Save Smart Folder", isPresented: $showingSaveSearchPrompt) {
            TextField("Name", text: $savedSearchName)
            Button("Save") { onSaveSearch(savedSearchName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save this search and its active filters in the sidebar.")
        }
    }

    @ViewBuilder
    private var searchControl: some View {
        if isSearchExpanded {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain)
                    .frame(minWidth: 100, idealWidth: 150, maxWidth: 190)
                    .onSubmit { onSearch(searchText, searchScope, naturalLanguageSearch) }
                    .focused($searchFocused)
                    .task {
                        await Task.yield()
                        guard !Task.isCancelled, isSearchExpanded else { return }
                        searchFocused = true
                    }
                    .accessibilityLabel("Search files")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        onSearch("", searchScope, naturalLanguageSearch)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
                searchOptionsMenu
                Button(action: closeSearch) {
                    Image(systemName: "xmark")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide search")
                .help("Hide search")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 7))
        } else {
            toolButton("magnifyingglass", label: "Search files", action: openSearch)
                .foregroundStyle(isShowingSearchResults ? Color.textPrimary : Color.textSecondary)
                .background(isShowingSearchResults ? Color.cardSelected : Color.clear, in: Capsule())
        }
    }

    private var searchOptionsMenu: some View {
        Menu {
            Picker("Search scope", selection: $searchScope) {
                Text("This Folder").tag(SearchScope.currentFolder)
                Text("This Folder and Subfolders").tag(SearchScope.recursive)
                Text("Everywhere (Spotlight)").tag(SearchScope.global)
            }
            Toggle("Natural-language query", isOn: $naturalLanguageSearch)
                .disabled(searchScope != .global)
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Search options")
    }

    private var isShowingSearchResults: Bool {
        switch tab.location {
        case .search, .smartFolder: true
        default: false
        }
    }

    private var canScanForDuplicates: Bool {
        if case .folder = tab.location { return true }
        return false
    }

    private var canSaveCurrentSearch: Bool {
        if case .search = tab.location {
            return !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
    }

    private func openSearch() {
        isSearchExpanded = true
        searchFocused = true
    }

    private func closeSearch() {
        isSearchExpanded = false
        searchFocused = false
    }

    private func updateSearchFields(for location: Location) {
        let query: SearchQuery
        switch location {
        case .search(let value):
            query = value
        case .smartFolder(let savedSearch):
            query = savedSearch.query
        default:
            searchText = ""
            return
        }
        searchText = query.text
        searchScope = query.scope
        naturalLanguageSearch = query.naturalLanguage
    }

    private func toolButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .accessibilityLabel(label)
            .help(label)
    }

    private func panelToggle(_ symbol: String, label: String, panel: RightPanel) -> some View {
        toolButton(symbol, label: label) {
            window.rightPanel = window.rightPanel == panel ? nil : panel
        }
        .foregroundStyle(window.rightPanel == panel ? Color.textPrimary : Color.textSecondary)
        .background(window.rightPanel == panel ? Color.cardSelected : Color.clear, in: Capsule())
    }

    private var viewModePicker: some View {
        Picker("View", selection: $tab.viewMode) {
            Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
            Label("List", systemImage: "list.bullet").tag(ViewMode.list)
            Label("Columns", systemImage: "rectangle.split.3x1").tag(ViewMode.columns)
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .labelsHidden()
        .frame(width: 150)
        .accessibilityLabel("Content view")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $tab.sortKey) {
                ForEach(SortKey.allCases.filter { FeatureFlags.gitEnabled || $0 != .gitStatus }, id: \.self) { key in
                    Text(Self.title(for: key)).tag(key)
                }
            }
            Toggle("Ascending", isOn: $tab.sortAscending)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Sort")
    }

    private static func title(for key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
        case .tags: "Tags"
        case .gitStatus: "Git Status"
        }
    }
}

#if DEBUG
#Preview {
    let tab = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    BrowserToolbar(
        tab: tab,
        window: WindowModel(initialTab: tab),
        onUp: {},
        onHome: {},
        onRefresh: {},
        onSearch: { _, _, _ in },
        onSaveSearch: { _ in },
        onFindDuplicates: {},
        onOpenFolderInTerminal: {},
        duplicateScanRunning: false,
        onNewFolder: {}
    )
        .frame(width: 1200)
}
#endif
