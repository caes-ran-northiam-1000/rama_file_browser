import AppKit
import SwiftUI

/// Navigation, view, sort, search and panel controls.
struct BrowserToolbar: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    let onSearch: (String, SearchScope, Bool) -> Void
    @Binding var toolbarSearchModel: SearchModel?
    var gitStatus: GitStatus? = nil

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
                    if let gitStatus {
                        GitStatusPill(status: gitStatus) {
                            window.rightPanel = window.rightPanel == .git ? nil : .git
                        }
                    }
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
        HStack(spacing: 4) {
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
                        .padding(.leading, 24)
                        .padding(.trailing, 6)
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
                        .multilineTextAlignment(.leading)
                        .padding(.leading, 24)
                        .padding(.trailing, 6)
                        .onTapGesture {
                            isEditingAddress = true
                            addressFocused = true
                        }
                }
            }
            .frame(maxWidth: .infinity)
            Button(action: copyAddress) {
                bundledIcon("copy")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy address")
            .help("Copy address")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            addressError ? Color.red.opacity(0.1) : Color.searchAddressBackground,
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

    private func copyAddress() {
        let value = isEditingAddress
            ? addressText.trimmingCharacters(in: .whitespacesAndNewlines)
            : displayAddress
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func bundledIcon(_ name: String) -> Image {
        let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Icons")
            ?? Bundle.main.url(forResource: name, withExtension: "svg")
        if let url, let image = NSImage(contentsOf: url) {
            image.isTemplate = true
            return Image(nsImage: image)
        }
        return Image(systemName: name == "search" ? "magnifyingglass" : "doc.on.doc")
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
            bundledIcon("search")
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .foregroundStyle(.secondary)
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
            Color.searchAddressBackground,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private var searchButton: some View {
        Button(action: showSearch) {
            bundledIcon("search")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .foregroundStyle(.primary)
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
private struct GitStatusPill: View {
    let status: GitStatus
    let onSelect: () -> Void

    private var branchTitle: String {
        status.branch ?? status.shortHead.map { String($0.prefix(8)) } ?? "Detached"
    }

    private var stateColor: Color {
        switch status.pillState {
        case .clean: .green
        case .changes: .orange
        case .conflicts: .red
        }
    }

    private var summary: String {
        var parts = ["Git branch \(branchTitle)"]
        if !status.entries.isEmpty { parts.append("\(status.entries.count) local changes") }
        if status.ahead > 0 { parts.append("\(status.ahead) outgoing") }
        if status.behind > 0 { parts.append("\(status.behind) incoming") }
        if status.pillState == .conflicts { parts.append("conflicts present") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 6, height: 6)
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 10, weight: .medium))
                Text(branchTitle)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if status.ahead > 0 || status.behind > 0 {
                    Text("↑\(status.ahead) ↓\(status.behind)")
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Color.searchAddressBackground, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("git.status.pill")
        .help(summary)
    }
}

}
#endif
