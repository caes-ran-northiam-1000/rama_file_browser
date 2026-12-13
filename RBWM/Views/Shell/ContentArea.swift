import SwiftUI

/// Content column: navigation toolbar, path bar, filters and the selected content mode.
struct ContentArea: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    let cardSize: CardSizePreset
    let gitStatus: GitStatus?
    let commentedNames: Set<String>
    let onOpen: (FileItem) -> Void
    let onRefresh: () -> Void
    let onSearch: (String, SearchScope, Bool) -> Void
    let onSaveSearch: (String) -> Void
    let onNewFolder: () -> Void
    let onAction: (FileItem, FileItemAction) -> Void
    let onBackgroundAction: (FolderBackgroundAction, URL) -> Void
    let onDrop: ([URL], URL) -> Void

    @State private var preparedItems: PreparedItems?

    private struct PresentationKey: Equatable, Sendable {
        let tabID: UUID
        let contentRevision: Int
        let sortKey: SortKey
        let sortAscending: Bool
        let filters: FilterSet
        let commentedNames: Set<String>
    }

    private struct PreparedItems: Sendable {
        let key: PresentationKey
        let sorted: [FileItem]
        let folders: [FileItem]
        let files: [FileItem]
    }

    var body: some View {
        VStack(spacing: 0) {
            BrowserToolbar(
                tab: tab,
                window: window,
                onUp: { tab.goUp() },
                onHome: { tab.navigate(to: .folder(FileManager.default.homeDirectoryForCurrentUser)) },
                onRefresh: onRefresh,
                onSearch: onSearch,
                onSaveSearch: onSaveSearch,
                onNewFolder: onNewFolder
            )
            Divider()
            if window.showPathBar, case .folder(let url) = tab.location {
                BreadcrumbBar(url: url) { tab.navigate(to: .folder($0)) }
                Divider()
            }
            if case .loaded = tab.loadState {
                FilterBar(tab: tab)
                Divider()
            }
            stateView
                .background(Color.clear.contentShape(Rectangle()))
                .contextMenu {
                    if let folderURL = currentFolderURL {
                        FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
                    }
                }
        }
        .frame(minWidth: Metrics.contentMinWidth, maxWidth: .infinity, maxHeight: .infinity)
        .task(id: presentationKey) {
            let key = presentationKey
            let items = tab.items
            let filters = tab.filters
            let activeGitStatus = FeatureFlags.gitEnabled ? gitStatus : nil
            let activeCommentedNames = FeatureFlags.commentsEnabled ? commentedNames : []
            let worker = Task.detached(priority: .utility) {
                guard !Task.isCancelled else {
                    return PreparedItems(key: key, sorted: [], folders: [], files: [])
                }
                let filtered = FilterSetFiltering.apply(
                    items,
                    filters: filters,
                    gitStatus: activeGitStatus,
                    commentedNames: activeCommentedNames
                )
                guard !Task.isCancelled else {
                    return PreparedItems(key: key, sorted: [], folders: [], files: [])
                }
                let sorted = FileSort.sorted(
                    filtered,
                    by: key.sortKey,
                    ascending: key.sortAscending,
                    gitStatus: activeGitStatus
                )
                return PreparedItems(
                    key: key,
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
        switch tab.loadState {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            EmptyStateView(
                title: String(localized: "state.unavailable.title", defaultValue: "Can't show this location"),
                message: message,
                actionTitle: String(localized: "state.retry", defaultValue: "Try Again"),
                action: onRefresh
            )
        case .permissionDenied(let message):
            EmptyStateView(
                title: String(localized: "state.unavailable.title", defaultValue: "Can't show this location"),
                message: message,
                actionTitle: String(localized: "state.fullDiskAccess", defaultValue: "Open Full Disk Access Settings"),
                action: EmptyStateView.openPrivacySettings,
                secondaryActionTitle: String(localized: "state.retry", defaultValue: "Try Again"),
                secondaryAction: onRefresh
            )
        case .loaded:
            if tab.items.isEmpty {
                EmptyStateView(
                    title: tab.location.displayName,
                    message: isSearch ? "No matching items were found." : "This location is empty.",
                    actionTitle: isSearch ? "Clear search" : nil,
                    action: isSearch ? { onSearch("", .recursive, false) } : nil
                )
            } else if let preparedItems,
                      preparedItems.key == presentationKey,
                      preparedItems.sorted.isEmpty {
                EmptyStateView(
                    title: "No items match these filters",
                    message: "Try adjusting the filters or clear them to see everything in this location.",
                    actionTitle: "Clear Filters",
                    action: { tab.filters = FilterSet() }
                )
            } else {
                folderView
            }
        }
    }

    private var isSearch: Bool {
        switch tab.location {
        case .search, .smartFolder: true
        default: false
        }
    }

    @ViewBuilder
    private var folderView: some View {
        if let preparedItems, preparedItems.key == presentationKey {
            let selection = Bindable(tab).selection
            switch tab.viewMode {
            case .grid:
                GridContentView(
                    folders: preparedItems.folders,
                    files: preparedItems.files,
                    selection: selection,
                    cardSize: cardSize,
                    cornerStyle: window.cornerStyle,
                    folderURL: currentFolderURL,
                    onOpen: onOpen,
                    onAction: onAction,
                    onBackgroundAction: onBackgroundAction,
                    onDrop: onDrop
                )
            case .list:
                ListContentView(
                    items: preparedItems.sorted,
                    selection: selection,
                    gitStatus: FeatureFlags.gitEnabled ? gitStatus : nil,
                    cardSize: cardSize,
                    folderURL: currentFolderURL,
                    onOpen: onOpen,
                    onAction: onAction,
                    onBackgroundAction: onBackgroundAction
                )
            case .columns:
                ColumnsContentView(
                    items: preparedItems.sorted,
                    selection: selection,
                    onOpen: onOpen,
                    onAction: onAction,
                    cardSize: cardSize,
                    cornerStyle: window.cornerStyle,
                    folderURL: currentFolderURL,
                    onBackgroundAction: onBackgroundAction,
                    showHidden: window.showHidden,
                    sortKey: tab.sortKey,
                    sortAscending: tab.sortAscending,
                    filters: tab.filters,
                    gitStatus: FeatureFlags.gitEnabled ? gitStatus : nil
                )
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var presentationKey: PresentationKey {
        PresentationKey(
            tabID: tab.id,
            contentRevision: tab.contentRevision,
            sortKey: tab.sortKey,
            sortAscending: tab.sortAscending,
            filters: tab.filters,
            commentedNames: FeatureFlags.commentsEnabled ? commentedNames : []
        )
    }

    private var currentFolderURL: URL? {
        guard case .folder(let url) = tab.location else { return nil }
        return url
    }
}
