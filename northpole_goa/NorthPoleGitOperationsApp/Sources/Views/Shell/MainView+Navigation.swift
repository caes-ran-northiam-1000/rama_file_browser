import AppKit
import SwiftUI

@MainActor
private final class ProgressiveDirectoryLoad {
    var pendingItems: [FileItem] = []
    var lastPublishedAt = ContinuousClock().now
    var hasPublishedInitialBatch = false
}

/// Navigation, loading and item selection for the active browser window.
@MainActor
extension MainView {
    // MARK: Navigation

    func open(_ item: FileItem, in tab: TabModel) {
        recordActivity(.open, item.name, at: item.url)
        Task {
            do {
                try await recentsStore.load()
                try await recentsStore.record(item.url)
            } catch {
                await MainActor.run { storeNotice = error.localizedDescription }
            }
        }
        if item.isDirectory {
            tab.navigate(to: .folder(item.url))
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func openInNewTab(_ item: FileItem, from tab: TabModel) {
        guard item.isDirectory else {
            open(item, in: tab)
            return
        }
        let newTab = TabModel(location: .folder(item.url), viewMode: tab.viewMode)
        newTab.sortKey = tab.sortKey
        newTab.sortAscending = tab.sortAscending
        window.tabs.append(newTab)
        window.selectTab(newTab.id)
        window.inspectedFolderURL = nil
        recordActivity(.open, item.name, at: item.url)
        Task {
            do {
                try await recentsStore.load()
                try await recentsStore.record(item.url)
            } catch {
                storeNotice = error.localizedDescription
            }
        }
    }

    func addTab() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let mode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "rbwm.defaultViewMode") ?? "grid") ?? .grid
        let tab = TabModel(location: .folder(home), viewMode: mode)
        window.tabs.append(tab)
        window.selectTab(tab.id)
    }

    func closeTab(_ id: TabModel.ID) {
        if window.secondaryPane?.id == id {
            window.setDualPaneEnabled(false)
            secondaryToolbarSearchModel = nil
            return
        }
        guard window.tabs.count > 1, let index = window.tabs.firstIndex(where: { $0.id == id }) else { return }
        syncPinnedTabSnapshot(window.tabs[index].snapshot)
        window.recordClosed(window.tabs[index])
        window.tabs.remove(at: index)

        if window.selectedTabID == id {
            window.selectedTabID = window.tabs[max(0, index - 1)].id
        }
        window.persistSession()
    }

    func performBrowserCommand(_ command: BrowserCommand, in tab: TabModel) {
        switch command {
        case .navigate, .back, .forward, .openParent, .openSelected, .focusGoToFolder:
            performNavigationCommand(command, in: tab)
        case .toggleHidden, .toggleToolbar, .viewOptions, .connectToServer,
             .toggleDualPane, .focusPrimaryPane, .focusSecondaryPane:
            performViewCommand(command, in: tab)
        default:
            performFileCommand(command, in: tab)
        }
    }

    private func navigate(to location: Location, in tab: TabModel) {
        if case .folder(let url) = location {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                showErrorMessage(String(localized: "That location is not an available folder."))
                return
            }
        }
        tab.navigate(to: location)
    }

    func openQuickOpen(_ url: URL, isDirectory: Bool, in tab: TabModel) {
        if isDirectory {
            pendingQuickOpenSelectionURL = nil
            navigate(to: .folder(url), in: tab)
        } else {
            pendingQuickOpenSelectionURL = url
            navigate(to: .folder(url.deletingLastPathComponent()), in: tab)
        }
    }

    private func performNavigationCommand(_ command: BrowserCommand, in tab: TabModel) {
        switch command {
        case .navigate(let location):
            navigate(to: location, in: tab)
        case .back:
            tab.goBack()
        case .forward:
            tab.goForward()
        case .openParent:
            tab.goUp()
        case .openSelected:
            for item in selectedItems(in: tab) { open(item, in: tab) }
        case .focusGoToFolder:
            NotificationCenter.default.post(name: .rbwmFocusGoToFolder, object: tab.id)
        default:
            break
        }
    }

    private func performViewCommand(_ command: BrowserCommand, in tab: TabModel) {
        switch command {
        case .toggleHidden:
            window.showHidden.toggle()
            Task { await load(tab, recordRecent: false) }
        case .toggleToolbar:
            window.showToolbar.toggle()
        case .viewOptions:
            window.showViewOptions.toggle()
        case .connectToServer:
            isConnectServerPresented = true
        case .toggleDualPane:
            window.setDualPaneEnabled(!window.isDualPaneEnabled)
        case .focusPrimaryPane:
            window.focusPane(.primary)
        case .focusSecondaryPane:
            window.focusPane(.secondary)
        default:
            break
        }
    }

    func performFileCommand(_ command: BrowserCommand, in tab: TabModel) {
        switch command {
        case .copy, .cut, .paste, .movePaste:
            performClipboardCommand(command, in: tab)
        case .duplicate, .moveToBin, .emptyTrash, .rename, .selectAll, .quickLook, .print, .showOriginal,
             .newFolderWithSelection:
            performSelectionCommand(command, in: tab)
        default:
            break
        }
    }

    private func performClipboardCommand(_ command: BrowserCommand, in tab: TabModel) {
        switch command {
        case .copy:
            copySelection(in: tab)
        case .cut:
            copySelection(in: tab, cut: true)
        case .paste:
            pasteSelection(in: tab)
        case .movePaste:
            pasteSelection(in: tab, moving: true)
        default:
            break
        }
    }

    private func performSelectionCommand(_ command: BrowserCommand, in tab: TabModel) {
        switch command {
        case .duplicate:
            duplicateSelection(in: tab)
        case .moveToBin:
            requestTrash(selectedItems(in: tab), in: tab)
        case .emptyTrash:
            isEmptyTrashConfirmationPresented = true
        case .rename:
            renameSelection(in: tab)
        case .selectAll:
            tab.selection = Set(tab.items.map(\.id))
        case .quickLook:
            quickLookSelection(in: tab)
        case .print:
            printSelection(in: tab)
        case .showOriginal:
            showOriginalSelection(in: tab)
        case .newFolderWithSelection:
            newFolderWithSelection(in: tab)
        default:
            break
        }
    }

    private func renameSelection(in tab: TabModel) {
        let items = selectedItems(in: tab)
        guard items.count == 1, let item = items.first else {
            showErrorMessage(String(localized: "Select one item to rename."))
            return
        }
        beginRename(item, in: tab)
    }

    private func quickLookSelection(in tab: TabModel) {
        guard let item = selectedItems(in: tab).first else { return }
        NotificationCenter.default.post(
            name: .rbwmQuickLookSelected,
            object: QuickLookRequest(tabID: tab.id, url: item.url)
        )
    }

    private func newFolderWithSelection(in tab: TabModel) {
        guard case .folder(let folderURL) = tab.location else {
            showErrorMessage(String(localized: "Create a folder while browsing a real folder."))
            return
        }
        pendingFolderContentsURLs = selectedItems(in: tab).map(\.url)
        beginCreateFolder(in: folderURL, tab: tab)
    }

    func detachTab(_ id: TabModel.ID) {
        guard let index = window.tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = window.tabs[index]
        syncPinnedTabSnapshot(tab.snapshot)
        openWindow(value: DetachedTabWindow(snapshot: tab.snapshot))

        if window.tabs.count > 1 {
            window.tabs.remove(at: index)
            if window.selectedTabID == id {
                window.selectedTabID = window.tabs[max(0, index - 1)].id
            }
        } else {
            let replacement = TabModel(
                location: .folder(FileManager.default.homeDirectoryForCurrentUser),
                viewMode: tab.viewMode
            )
            window.tabs = [replacement]
            window.selectedTabID = replacement.id
        }
        window.persistSession()
    }

    func syncPinnedTabSnapshot(_ snapshot: TabSnapshot) {
        Task { @MainActor in
            do {
                try await PinnedTabStore.shared.syncSnapshots([snapshot])
            } catch {
                storeNotice = error.localizedDescription
            }
        }
    }

    func performSearch(
        _ text: String,
        scope: SearchScope,
        naturalLanguage: Bool,
        in tab: TabModel,
        searchRoot: URL? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            switch tab.location {
            case .search(let query):
                tab.navigate(to: query.root.map(Location.folder) ?? .folder(FileManager.default.homeDirectoryForCurrentUser))
            default:
                break
            }
            return
        }
        let existingSearchRoot: URL? = {
            guard case .search(let existingQuery) = tab.location else { return nil }
            return existingQuery.root
        }()
        let root = scope == .global
            ? nil
            : (
                searchRoot
                    ?? toolbarSearchModel?.root
                    ?? folderURL(of: tab)
                    ?? existingSearchRoot
                    ?? FileManager.default.homeDirectoryForCurrentUser
            )
        let query = SearchQuery(
            text: trimmed,
            scope: scope,
            root: root,
            naturalLanguage: scope == .global && naturalLanguage
        )
        if case .search = tab.location {
            tab.updateSearch(query)
        } else {
            tab.navigate(to: .search(query))
        }
    }

    // MARK: Loading

    @MainActor
    func load(_ tab: TabModel, recordRecent: Bool = true) async {
        let requestedLocation = tab.location
        tab.loadState = .loading
        do {
            let loadedItems = try await loadItems(for: requestedLocation, in: tab)
            guard !Task.isCancelled, tab.location == requestedLocation else { return }
            guard await retainSelection(in: tab, from: loadedItems, at: requestedLocation) else { return }
            if case .folder = requestedLocation {
                // The streaming enumerator has already appended every batch to the tab.
            } else {
                tab.items = loadedItems
            }
            tab.loadState = .loaded
            if let pendingURL = pendingQuickOpenSelectionURL,
               case .folder(let directory) = requestedLocation,
               directory.standardizedFileURL
                   == pendingURL.deletingLastPathComponent().standardizedFileURL {
                if let item = loadedItems.first(where: {
                    $0.url.standardizedFileURL == pendingURL.standardizedFileURL
                }) {
                    tab.selection = [item.id]
                }
                pendingQuickOpenSelectionURL = nil
            }
            await recordRecentIfNeeded(for: requestedLocation, enabled: recordRecent)
        } catch {
            handleLoadFailure(error, in: tab, requestedLocation: requestedLocation)
        }
    }

    private func loadItems(for location: Location, in tab: TabModel) async throws -> [FileItem] {
        guard case .folder(let directory) = location else {
            return try await items(for: location)
        }
        return try await progressivelyLoadDirectory(directory, in: tab, expectedLocation: location)
    }

    private func retainSelection(
        in tab: TabModel,
        from items: [FileItem],
        at requestedLocation: Location
    ) async -> Bool {
        guard !tab.selection.isEmpty else { return true }
        let itemIDs = await Task.detached(priority: .utility) {
            Set(items.map(\.url))
        }.value
        guard !Task.isCancelled, tab.location == requestedLocation else { return false }
        tab.selection.formIntersection(itemIDs)
        return true
    }

    private func recordRecentIfNeeded(for location: Location, enabled: Bool) async {
        guard enabled, case .folder(let url) = location else { return }
        do {
            try await recentsStore.record(url)
        } catch {
            storeNotice = error.localizedDescription
        }
    }

    private func handleLoadFailure(_ error: Error, in tab: TabModel, requestedLocation: Location) {
        guard !Task.isCancelled, tab.location == requestedLocation else { return }
        tab.items = []
        if let fileSystemError = error as? FileSystemError {
            if case .permissionDenied = fileSystemError {
                tab.loadState = .permissionDenied(fileSystemError.userMessage)
            } else {
                tab.loadState = .failed(fileSystemError.userMessage)
            }
        } else {
            tab.loadState = .failed(error.localizedDescription)
        }
    }

    private func progressivelyLoadDirectory(
        _ directory: URL,
        in tab: TabModel,
        expectedLocation: Location
    ) async throws -> [FileItem] {
        let loadState = ProgressiveDirectoryLoad()
        tab.items = []
        try await fileSystem.listBatches(
            directory,
            showHidden: window.showHidden,
            batchSize: 1_024
        ) { batch in
            try Task.checkCancellation()
            guard tab.location == expectedLocation else { throw CancellationError() }
            loadState.pendingItems.append(contentsOf: batch)
            let now = ContinuousClock().now
            let shouldPublish = !loadState.hasPublishedInitialBatch
                || loadState.lastPublishedAt.duration(to: now) >= .milliseconds(350)
            if shouldPublish {
                tab.appendItems(loadState.pendingItems)
                loadState.pendingItems.removeAll(keepingCapacity: true)
                loadState.hasPublishedInitialBatch = true
                loadState.lastPublishedAt = now
            }
        }
        if !loadState.pendingItems.isEmpty {
            tab.appendItems(loadState.pendingItems)
        }
        return tab.items
    }

    private func items(for location: Location) async throws -> [FileItem] {
        switch location {
        case .folder(let url):
            return try await fileSystem.list(url, showHidden: window.showHidden)
        case .pinned:
            return await makeItems(try await PinnedStore.shared.pinnedURLs())
        case .recents:
            try await recentsStore.load()
            return await makeItems(try await recentsStore.resolvedURLs())
        case .search(let query):
            return try await searchService.search(query, showHidden: window.showHidden)
        }
    }

    func makeItems(_ urls: [URL]) async -> [FileItem] {
        await Task.detached(priority: .utility) {
            urls.compactMap { try? FileItem(url: $0) }
        }.value
    }
}
