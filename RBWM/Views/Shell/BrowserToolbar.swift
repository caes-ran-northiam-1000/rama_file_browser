import SwiftUI

/// Navigation, view, sort, search and panel controls.
struct BrowserToolbar: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    let onSearch: (String, SearchScope, Bool) -> Void
    @Binding var toolbarSearchModel: SearchModel?

    @State private var searchText = ""
    @State private var searchScope: SearchScope = .recursive
    @State private var naturalLanguageSearch = false
    @State private var isSearchVisible = false
    @FocusState private var searchFocused: Bool
    @State private var addressText = ""
    @State private var isEditingAddress = false
    @State private var addressError = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    searchButton
                    Button {
                        window.showingOptionsPanel.toggle()
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(Color.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .rotationEffect(.degrees(90))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 8)
                    .accessibilityLabel("More options")
                }
                .frame(maxWidth: .infinity)

                if window.showPathBar {
                    addressBar
                        .frame(width: min(500, max(0, geometry.size.width * 0.3)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 56)
        .padding(.horizontal, 12)
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusSearch)) { _ in
            showSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusNaturalSearch)) { _ in
            showNaturalLanguageSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusGoToFolder)) { notification in
            guard let requestedTabID = notification.object as? UUID, requestedTabID == tab.id else { return }
            window.showPathBar = true
            addressText = displayAddress
            isEditingAddress = true
            addressFocused = true
        }
        .onChange(of: tab.location) { _, location in
            updateSearchFields(for: location)
        }
        .onAppear {
            updateSearchFields(for: tab.location)
            updateAddressField()
        }
        .onChange(of: tab.location) { _, _ in
            updateAddressField()
        }
    }

    private var addressBar: some View {
        ZStack(alignment: .leading) {
            if addressError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .padding(.leading, 10)
            }
            if isEditingAddress {
                TextField("Address", text: $addressText)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .focused($addressFocused)
                    .onSubmit {
                        validateAndNavigate()
                    }
            } else {
                Text(displayAddress)
                    .foregroundStyle(addressError ? .red : .textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .onTapGesture {
                        isEditingAddress = true
                        addressFocused = true
                    }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            addressError ? Color.red.opacity(0.1) : Color.cardBackground,
            in: Capsule()
        )
        .onChange(of: addressFocused) { _, focused in
            if !focused {
                isEditingAddress = false
                validateAndNavigate()
            }
        }
    }

    private var displayAddress: String {
        switch tab.location {
        case .folder(let url):
            return url.path
        case .pinned:
            return "/pinned"
        case .recents:
            return "/recents"
        case .smartFolder(let savedSearch):
            return "/smartfolder/\(savedSearch.name)"
        case .search(let query):
            return "/search/\(query.text)"
        }
    }

    private func updateAddressField() {
        addressText = displayAddress
        addressError = false
    }

    private enum PathKind: Sendable { case folder, file, missing }

    private func validateAndNavigate() {
        let trimmed = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addressError = true
            return
        }

        // The existence check touches the disk, which can stall on network volumes, so it runs off the main actor.
        Task {
            let kind = await Task.detached(priority: .userInitiated) { () -> PathKind in
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDirectory) else { return .missing }
                return isDirectory.boolValue ? .folder : .file
            }.value

            switch kind {
            case .folder:
                tab.navigate(to: .folder(URL(fileURLWithPath: trimmed)))
                addressError = false
            case .file:
                addressError = true
            case .missing:
                if trimmed == "/recents" {
                    tab.navigate(to: .recents)
                    addressError = false
                } else if trimmed == "/pinned" {
                    tab.navigate(to: .pinned)
                    addressError = false
                } else {
                    addressError = true
                }
            }

            if addressError {
                addressText = "address not found"
            } else {
                updateAddressField()
            }
        }
    }

    @ViewBuilder
    private var searchControl: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.system(size: 13))
            if let model = toolbarSearchModel {
                TextField("Search", text: Binding(
                    get: { model.query },
                    set: {
                        model.query = $0
                        onSearch($0, model.scope, model.naturalLanguage)
                    }
                ))
                    .textFieldStyle(.plain)
                    .frame(minWidth: 120, idealWidth: 180, maxWidth: 240)
                    .onSubmit { model.submit() }
                    .onExitCommand { hideSearch() }
                    .focused($searchFocused)
                    .accessibilityLabel("Search files")
            } else {
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain)
                    .frame(minWidth: 120, idealWidth: 180, maxWidth: 240)
                    .onSubmit { onSearch(searchText, searchScope, naturalLanguageSearch) }
                    .onExitCommand { hideSearch() }
                    .focused($searchFocused)
                    .accessibilityLabel("Search files")
            }
            if let model = toolbarSearchModel, !model.query.isEmpty {
                Button {
                    model.query = ""
                    onSearch("", model.scope, model.naturalLanguage)
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            } else if !searchText.isEmpty {
                Button {
                    searchText = ""
                    onSearch("", searchScope, naturalLanguageSearch)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            if toolbarSearchModel != nil {
                searchOptionsMenuForModel
            } else {
                searchOptionsMenu
            }
            Button(action: hideSearch) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide search")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            (toolbarSearchModel != nil && !(toolbarSearchModel?.query.isEmpty ?? true)) || isShowingSearchResults
                ? Color.cardSelected
                : Color.cardBackground,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private var searchButton: some View {
        Button(action: showSearch) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isSearchVisible, arrowEdge: .top) {
            searchControl
                .frame(width: 380)
                .padding(12)
                .onAppear { searchFocused = true }
        }
        .accessibilityLabel("Search files")
        .help("Search files")
    }

    private var searchOptionsMenuForModel: some View {
        Menu {
            Picker("Search scope", selection: Binding(
                get: { toolbarSearchModel?.scope ?? searchScope },
                set: { newValue in
                    if let model = toolbarSearchModel {
                        model.scope = newValue
                        onSearch(model.query, newValue, model.naturalLanguage)
                    }
                    searchScope = newValue
                }
            )) {
                Text("This Folder").tag(SearchScope.currentFolder)
                Text("This Folder and Subfolders").tag(SearchScope.recursive)
                Text("Everywhere (Spotlight)").tag(SearchScope.global)
            }
            if let model = toolbarSearchModel {
                Toggle("Natural-language query", isOn: Binding(
                    get: { model.naturalLanguage },
                    set: {
                        model.naturalLanguage = $0
                        onSearch(model.query, model.scope, $0)
                    }
                ))
                .disabled(model.scope != .global)
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Search options")
    }

    private func showSearch() {
        isSearchVisible = true
        searchFocused = true
    }

    private func hideSearch() {
        searchFocused = false
        isSearchVisible = false
    }

    private func showNaturalLanguageSearch() {
        searchScope = .global
        naturalLanguageSearch = true
        if let model = toolbarSearchModel {
            model.scope = .global
            model.naturalLanguage = true
            onSearch(model.query, .global, true)
        }
        showSearch()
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

    private static func title(for key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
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
        onSearch: { _, _, _ in },
        toolbarSearchModel: .constant(nil)
    )
        .frame(width: 1200)
}
#endif
