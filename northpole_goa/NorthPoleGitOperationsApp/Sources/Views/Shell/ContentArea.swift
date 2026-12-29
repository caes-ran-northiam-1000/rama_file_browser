import AppKit
import SwiftUI

/// Content column: navigation toolbar, path bar and the selected content mode.
struct ContentArea: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    @Environment(\.rbwmTextScale) private var baseTextScale
    let cardSize: CardSizePreset
    let gitStatus: GitStatus?
    let commentedNames: Set<String>
    let onOpen: (FileItem) -> Void
    let onRefresh: () -> Void
    let onSearch: (String, SearchScope, Bool) -> Void
    let onAction: (FileItem, FileItemAction) -> Void
    let onBackgroundAction: (FolderBackgroundAction, URL) -> Void
    let onDrop: ([URL], URL) -> Void
    @Binding var toolbarSearchModel: SearchModel?

    @State private var preparedItems: PreparedItems?
    @State private var backgroundImage: NSImage?
    @State private var paneCommentedNames: Set<String>?
    @State private var pinnedPaths = Set<String>()
    @State private var pinnedStoreError: String?

    private struct PresentationKey: Equatable, Sendable {
        let tabID: UUID
        let location: Location
        let contentRevision: Int
        let sortKey: SortKey
        let sortAscending: Bool
        let filters: FilterSet
        let commentedNames: Set<String>
        let gitStatus: GitStatus?

        func hasSamePresentationOptions(as other: PresentationKey) -> Bool {
            tabID == other.tabID
                && location == other.location
                && sortKey == other.sortKey
                && sortAscending == other.sortAscending
                && filters == other.filters
                && commentedNames == other.commentedNames
                && gitStatus == other.gitStatus
        }
    }

    private struct PreparedItems: Sendable {
        let key: PresentationKey
        let sourceCount: Int
        let sorted: [FileItem]
        let folders: [FileItem]
        let files: [FileItem]
    }

    private func openSearchInsideFolder(_ folder: URL, query: String, searchContents: Bool) {
        let nextModel = SearchModel(root: folder, query: query)
        nextModel.scope = .recursive
        nextModel.searchContents = searchContents
        toolbarSearchModel = nextModel
    }

    @ViewBuilder
    private func toolbarSearchView(_ model: SearchModel) -> some View {
        SearchPanelView(
            model: model,
            browserTab: tab,
            onDrop: { urls, folder in onDrop(urls, folder) },
            onOpenFolder: { tab.navigate(to: .folder($0)) },
            onSearchInsideFolder: { folder, query, searchContents in
                openSearchInsideFolder(folder, query: query, searchContents: searchContents)
            },
            onClose: { toolbarSearchModel = nil }
        )
        .id(ObjectIdentifier(model))
        .transition(.opacity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let toolbarSearchModel {
                    toolbarSearchView(toolbarSearchModel)
                } else {
                    stateView
                        .environment(\.rbwmTextScale, contentTextScale)
                        .transition(.opacity)
                }
            }
            .rbwmAnimate(toolbarSearchModel != nil, using: RBWMMotion.content)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                contentBackground
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            .background(Color.clear.contentShape(Rectangle()))
            .rbwmFileDropTarget(destination: currentFolderURL, isEnabled: currentFolderURL != nil) { urls in
                guard let destination = currentFolderURL else { return }
                onDrop(urls, destination)
            }
            .contextMenu {
                if let folderURL = currentFolderURL {
                    FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: loadBackgroundImage)
        .task {
            await refreshPinnedItems()
        }
        .onChange(of: window.backgroundImagePath) { _, _ in loadBackgroundImage() }
        .onChange(of: tab.location) { _, location in
            if case .search(let query) = location {
                let root = query.root ?? toolbarSearchModel?.root ?? FileManager.default.homeDirectoryForCurrentUser
                if let model = toolbarSearchModel,
                   model.root.standardizedFileURL == root.standardizedFileURL {
                    model.query = query.text
                    model.scope = query.scope
                    model.naturalLanguage = query.naturalLanguage
                    model.searchContents = query.searchContents
                } else {
                    let model = SearchModel(root: root, query: query.text)
                    model.scope = query.scope
                    model.naturalLanguage = query.naturalLanguage
                    model.searchContents = query.searchContents
                    toolbarSearchModel = model
                }
            } else {
                toolbarSearchModel = nil
            }
        }
        .task(id: commentLookupKey) {
            await refreshPaneComments()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmCommentsChanged)) { _ in
            Task { await refreshPaneComments() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStorePinnedItemsChanged)) { _ in
            Task { await refreshPinnedItems() }
        }
        .alert("Pinned Items", isPresented: Binding(
            get: { pinnedStoreError != nil },
            set: { if !$0 { pinnedStoreError = nil } }
        )) {
            Button("OK", role: .cancel) { pinnedStoreError = nil }
        } message: {
            Text(pinnedStoreError ?? "")
        }
        .task(id: presentationKey) {
            let key = presentationKey
            let items = tab.items
            let previous = preparedItems
            let appendedItems: [FileItem]? = {
                guard let previous,
                      previous.key.hasSamePresentationOptions(as: key),
                      let range = tab.appendedItemRange,
                      range.lowerBound == previous.sourceCount,
                      range.upperBound == items.count else { return nil }
                return Array(items[range])
            }()
            let filters = tab.location == .pinned ? FilterSet() : tab.filters
            let activeGitStatus = FeatureFlags.gitEnabled ? gitStatus : nil
            let activeCommentedNames = tab.location == .pinned ? [] : effectiveCommentedNames
            let worker = Task.detached(priority: .utility) {
                guard !Task.isCancelled else {
                    return PreparedItems(
                        key: key, sourceCount: items.count, sorted: [], folders: [], files: []
                    )
                }

                let sorted: [FileItem]
                if let previous, let appendedItems {
                    let filteredAdditions = FilterSetFiltering.apply(
                        appendedItems,
                        filters: filters,
                        gitStatus: activeGitStatus,
                        commentedNames: activeCommentedNames
                    )
                    guard !Task.isCancelled else {
                        return PreparedItems(
                            key: key, sourceCount: items.count, sorted: [], folders: [], files: []
                        )
                    }
                    sorted = FileSort.merging(
                        previous.sorted,
                        with: filteredAdditions,
                        by: key.sortKey,
                        ascending: key.sortAscending,
                        gitStatus: activeGitStatus
                    )
                } else {
                    let filtered = FilterSetFiltering.apply(
                        items,
                        filters: filters,
                        gitStatus: activeGitStatus,
                        commentedNames: activeCommentedNames
                    )
                    guard !Task.isCancelled else {
                        return PreparedItems(
                            key: key, sourceCount: items.count, sorted: [], folders: [], files: []
                        )
                    }
                    sorted = FileSort.sorted(
                        filtered,
                        by: key.sortKey,
                        ascending: key.sortAscending,
                        gitStatus: activeGitStatus
                    )
                }

                return PreparedItems(
                    key: key,
                    sourceCount: items.count,
                    sorted: sorted,
                    folders: sorted.filter(\.isDirectory),
                    files: sorted.filter { !$0.isDirectory }
                )
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            preparedItems = result
        }
    }

    @ViewBuilder
    private var stateView: some View {
        Group {
            switch tab.loadState {
            case .idle:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .transition(.opacity)
            case .loading:
                if tab.items.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .transition(.opacity)
                } else {
                    folderView
                }
            case .failed(let message):
                EmptyStateView(
                    title: String(localized: "state.unavailable.title", defaultValue: "Can't show this location"),
                    message: message,
                    actionTitle: String(localized: "state.retry", defaultValue: "Try Again"),
                    action: onRefresh
                )
                .transition(.opacity)
            case .permissionDenied(let message):
                EmptyStateView(
                    title: String(localized: "state.unavailable.title", defaultValue: "Can't show this location"),
                    message: message,
                    actionTitle: String(localized: "state.fullDiskAccess", defaultValue: "Open Full Disk Access Settings"),
                    action: EmptyStateView.openPrivacySettings,
                    secondaryActionTitle: String(localized: "state.retry", defaultValue: "Try Again"),
                    secondaryAction: onRefresh
                )
                .transition(.opacity)
            case .loaded:
                if tab.items.isEmpty {
                    EmptyStateView(
                        title: tab.location.displayName,
                        message: isSearch ? "No matching items were found." : "This location is empty.",
                        actionTitle: isSearch ? "Clear search" : nil,
                        action: isSearch ? { onSearch("", .recursive, false) } : nil
                    )
                    .transition(.opacity)
                } else if let preparedItems,
                          preparedItems.key == presentationKey,
                          preparedItems.sorted.isEmpty {
                    EmptyStateView(
                        title: "No items match these filters",
                        message: "Try adjusting the filters or clear them to see everything in this location.",
                        actionTitle: "Clear Filters",
                        action: { tab.filters = FilterSet() }
                    )
                    .transition(.opacity)
                } else {
                    folderView
                }
            }
        }
        .rbwmAnimate(String(describing: tab.loadState), using: RBWMMotion.content)
    }

    private struct CommentLookupKey: Hashable {
        let tabID: UUID
        let folderPath: String?
        let enabled: Bool
    }

    private var commentLookupKey: CommentLookupKey {
        CommentLookupKey(
            tabID: tab.id,
            folderPath: commentsFolderURL?.standardizedFileURL.path,
            enabled: FeatureFlags.commentsEnabled
        )
    }

    private var commentsFolderURL: URL? {
        switch tab.location {
        case .folder(let url):
            url
        case .search(let query):
            query.root
        case .pinned, .recents:
            nil
        }
    }

    private var effectiveCommentedNames: Set<String> {
        paneCommentedNames ?? (FeatureFlags.commentsEnabled ? commentedNames : [])
    }

    @MainActor
    private func refreshPaneComments() async {
        guard FeatureFlags.commentsEnabled, let folder = commentsFolderURL else {
            paneCommentedNames = []
            return
        }
        do {
            paneCommentedNames = try await CommentsStore.shared.commentedItemNames(in: folder)
        } catch {
            paneCommentedNames = []
        }
    }

    @MainActor
    private func refreshPinnedItems() async {
        do {
            let urls = try await PinnedStore.shared.pinnedURLs()
            pinnedPaths = Set(urls.map { $0.standardizedFileURL.path })
        } catch {
            pinnedStoreError = error.localizedDescription
        }
    }

    private var isSearch: Bool {
        switch tab.location {
        case .search: true
        default: false
        }
    }

    private var contentTextScale: CGFloat {
        (window.textSize / 12) * baseTextScale
    }

    @ViewBuilder
    private var contentBackground: some View {
        switch window.backgroundStyle {
        case .default:
            Color.sidePanelBackground
        case .colour:
            Color(hex: window.backgroundColor) ?? .white
        case .picture:
            if let backgroundImage {
                Image(nsImage: backgroundImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.clear
            }
        }
    }

    private func loadBackgroundImage() {
        guard let path = window.backgroundImagePath else {
            backgroundImage = nil
            return
        }
        backgroundImage = NSImage(contentsOfFile: path)
    }

    @ViewBuilder
    private var folderView: some View {
        ZStack {
            if let preparedItems, preparedItems.key == presentationKey {
                let selection = Bindable(tab).selection
                switch tab.location == .pinned ? .grid : tab.viewMode {
                case .grid:
                    GridContentView(
                        folders: preparedItems.folders,
                        files: preparedItems.files,
                        tabID: tab.id,
                        selection: selection,
                        gridSpacing: window.gridSpacing,
                        showIconPreview: window.showIconPreview,
                        pinnedPaths: pinnedPaths,
                        pinnedHomepageGroups: tab.location == .pinned,
                        folderURL: currentFolderURL,
                        onOpen: onOpen,
                        onAction: onAction,
                        onBackgroundAction: onBackgroundAction,
                        onDrop: onDrop
                    )
                    .transition(.opacity)
                case .list:
                    ListContentView(
                        items: preparedItems.sorted,
                        tabID: tab.id,
                        selection: selection,
                        gitStatus: FeatureFlags.gitEnabled ? gitStatus : nil,
                        cardSize: cardSize,
                        pinnedPaths: pinnedPaths,
                        folderURL: currentFolderURL,
                        onOpen: onOpen,
                        onAction: onAction,
                        onBackgroundAction: onBackgroundAction,
                        onDrop: onDrop
                    )
                    .transition(.opacity)
                case .columns:
                    ColumnsContentView(
                        items: preparedItems.sorted,
                        tabID: tab.id,
                        selection: selection,
                        onOpen: onOpen,
                        onAction: onAction,
                        cardSize: cardSize,
                        cornerStyle: window.cornerStyle,
                        pinnedPaths: pinnedPaths,
                        folderURL: currentFolderURL,
                        onBackgroundAction: onBackgroundAction,
                        onDrop: onDrop,
                        showHidden: window.showHidden,
                        sortKey: tab.sortKey,
                        sortAscending: tab.sortAscending,
                        filters: tab.filters,
                        gitStatus: FeatureFlags.gitEnabled ? gitStatus : nil,
                        backgroundStyle: window.backgroundStyle
                    )
                    .transition(.opacity)
                case .gallery:
                    GalleryContentView(
                        items: preparedItems.sorted,
                        tabID: tab.id,
                        selection: selection,
                        pinnedPaths: pinnedPaths,
                        folderURL: currentFolderURL,
                        onOpen: onOpen,
                        onAction: onAction,
                        onBackgroundAction: onBackgroundAction,
                        onDrop: onDrop
                    )
                    .transition(.opacity)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .transition(.opacity)
            }
        }
        .rbwmAnimate(tab.location == .pinned ? ViewMode.grid : tab.viewMode, using: RBWMMotion.content)
    }

    private var presentationKey: PresentationKey {
        PresentationKey(
            tabID: tab.id,
            location: tab.location,
            contentRevision: tab.contentRevision,
            sortKey: tab.sortKey,
            sortAscending: tab.sortAscending,
            filters: tab.filters,
            commentedNames: effectiveCommentedNames,
            gitStatus: FeatureFlags.gitEnabled ? gitStatus : nil
        )
    }

    private var currentFolderURL: URL? {
        guard case .folder(let url) = tab.location else { return nil }
        return url
    }
}
