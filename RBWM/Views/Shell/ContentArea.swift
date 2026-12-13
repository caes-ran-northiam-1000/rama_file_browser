import SwiftUI

/// Content column: navigation toolbar, path bar and the selected content mode.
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
    let onOpenFolderInTerminal: () -> Void
    let onNewFolder: () -> Void
    let onAction: (FileItem, FileItemAction) -> Void
    let onBackgroundAction: (FolderBackgroundAction, URL) -> Void
    let onDrop: ([URL], URL) -> Void
    @Binding var toolbarSearchModel: SearchModel?

    @State private var preparedItems: PreparedItems?
    @State private var paneCommentedNames: Set<String>?
    @State private var isDuplicateScanRunning = false
    @State private var duplicateScanTask: Task<Void, Never>?
    @State private var duplicateScanResult: DuplicateScanResult?
    @State private var duplicateScanRoot: URL?
    @State private var isDuplicateResultsPresented = false
    @State private var duplicateScanError: String?
    @State private var isDuplicateErrorPresented = false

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
        VStack(alignment: .leading, spacing: 0) {
            BrowserToolbar(
                tab: tab,
                window: window,
                onSearch: { text, scope, naturalLanguage in
                    onSearch(text, scope, naturalLanguage)
                },
                onSaveSearch: { name in
                    onSaveSearch(name)
                },
                onFindDuplicates: {
                    scanForDuplicates()
                },
                onOpenFolderInTerminal: onOpenFolderInTerminal,
                duplicateScanRunning: isDuplicateScanRunning,
                onNewFolder: {
                    onNewFolder()
                },
                toolbarSearchModel: $toolbarSearchModel
            )
            Group {
                if let toolbarSearchModel {
                    SearchPanelView(model: toolbarSearchModel) {
                        tab.navigate(to: .folder($0))
                    }
                } else {
                    stateView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.clear.contentShape(Rectangle()))
            .contextMenu {
                if let folderURL = currentFolderURL {
                    FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: tab.location) { _, location in
            if case .search(let query) = location {
                let root = query.root ?? toolbarSearchModel?.root ?? FileManager.default.homeDirectoryForCurrentUser
                if let model = toolbarSearchModel,
                   model.root.standardizedFileURL == root.standardizedFileURL {
                    model.query = query.text
                    model.scope = query.scope
                    model.naturalLanguage = query.naturalLanguage
                } else {
                    let model = SearchModel(root: root, query: query.text)
                    model.scope = query.scope
                    model.naturalLanguage = query.naturalLanguage
                    toolbarSearchModel = model
                }
            } else {
                toolbarSearchModel = nil
            }
        }
        .onDisappear { duplicateScanTask?.cancel() }
        .task(id: commentLookupKey) {
            await refreshPaneComments()
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmCommentsChanged)) { _ in
            Task { await refreshPaneComments() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFindDuplicates)) { _ in
            scanForDuplicates()
        }
        .sheet(isPresented: $isDuplicateResultsPresented) {
            if let duplicateScanResult, let duplicateScanRoot {
                DuplicateResultsSheet(root: duplicateScanRoot, result: duplicateScanResult)
            }
        }
        .alert("Duplicate Scan", isPresented: $isDuplicateErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(duplicateScanError ?? "The duplicate scan could not be completed.")
        }
        .task(id: presentationKey) {
            let key = presentationKey
            let items = tab.items
            let filters = tab.filters
            let activeGitStatus = FeatureFlags.gitEnabled ? gitStatus : nil
            let activeCommentedNames = effectiveCommentedNames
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
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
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
        case .smartFolder(let savedSearch):
            savedSearch.query.root
        case .recents, .tag:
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

    private func scanForDuplicates() {
        guard case .folder(let root) = tab.location, !isDuplicateScanRunning else { return }
        isDuplicateScanRunning = true
        duplicateScanResult = nil
        duplicateScanRoot = root
        duplicateScanTask = Task {
            defer {
                isDuplicateScanRunning = false
                duplicateScanTask = nil
            }
            do {
                let result = try await DuplicateDetectionService().scan(
                    in: root,
                    includingHidden: window.showHidden
                )
                guard !Task.isCancelled else { return }
                duplicateScanResult = result
                isDuplicateResultsPresented = true
            } catch is CancellationError {
                // A cancelled scan leaves the current browser state untouched.
            } catch {
                guard !Task.isCancelled else { return }
                duplicateScanError = error.localizedDescription
                isDuplicateErrorPresented = true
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
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var presentationKey: PresentationKey {
        PresentationKey(
            tabID: tab.id,
            contentRevision: tab.contentRevision,
            sortKey: tab.sortKey,
            sortAscending: tab.sortAscending,
            filters: tab.filters,
            commentedNames: effectiveCommentedNames
        )
    }

    private var currentFolderURL: URL? {
        guard case .folder(let url) = tab.location else { return nil }
        return url
    }
}
