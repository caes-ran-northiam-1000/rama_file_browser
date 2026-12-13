import AppKit
import SwiftUI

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
        window.assignToActivePane(newTab.id)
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
        window.assignToActivePane(tab.id)
    }

    func closeTab(_ id: TabModel.ID) {
        guard window.tabs.count > 1, let index = window.tabs.firstIndex(where: { $0.id == id }) else { return }
        window.recordClosed(window.tabs[index])
        window.tabs.remove(at: index)

        if window.selectedTabID == id {
            window.selectedTabID = window.tabs[max(0, index - 1)].id
        }
        if window.secondaryTabID == id {
            window.secondaryTabID = nil
            window.dualPaneEnabled = false
        }
        if window.dualPaneEnabled, window.selectedTabID == window.secondaryTabID {
            if let replacement = window.tabs.first(where: { $0.id != window.selectedTabID }) {
                window.secondaryTabID = replacement.id
            } else {
                window.closeSecondaryPane()
            }
        }
        if !window.dualPaneEnabled || window.secondaryTabID == nil {
            window.activePane = .primary
        }
        window.persistSession()
    }

    func performSearch(
        _ text: String,
        scope: SearchScope,
        naturalLanguage: Bool,
        in tab: TabModel
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            switch tab.location {
            case .search(let query):
                tab.navigate(to: query.root.map(Location.folder) ?? .folder(FileManager.default.homeDirectoryForCurrentUser))
            case .smartFolder(let savedSearch):
                tab.filters = FilterSet()
                tab.navigate(to: .folder(savedSearch.query.root ?? FileManager.default.homeDirectoryForCurrentUser))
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
            : (folderURL(of: tab) ?? existingSearchRoot ?? FileManager.default.homeDirectoryForCurrentUser)
        tab.navigate(to: .search(SearchQuery(
            text: trimmed,
            scope: scope,
            root: root,
            naturalLanguage: scope == .global && naturalLanguage
        )))
    }

    // MARK: Loading

    @MainActor
    func load(_ tab: TabModel, recordRecent: Bool = true) async {
        let requestedLocation = tab.location
        tab.loadState = .loading
        do {
            let items = try await items(for: requestedLocation)
            guard !Task.isCancelled, tab.location == requestedLocation else { return }
            if !tab.selection.isEmpty {
                let itemIDs = await Task.detached(priority: .utility) {
                    Set(items.map(\.url))
                }.value
                guard !Task.isCancelled, tab.location == requestedLocation else { return }
                tab.selection.formIntersection(itemIDs)
            }
            tab.items = items
            tab.loadState = .loaded
            if recordRecent, case .folder(let url) = requestedLocation {
                do { try await recentsStore.record(url) } catch { storeNotice = error.localizedDescription }
            }
        } catch let error as FileSystemError {
            guard !Task.isCancelled else { return }
            tab.items = []
            if case .permissionDenied = error {
                tab.loadState = .permissionDenied(error.userMessage)
            } else {
                tab.loadState = .failed(error.userMessage)
            }
        } catch {
            guard !Task.isCancelled else { return }
            tab.items = []
            tab.loadState = .failed(error.localizedDescription)
        }
    }

    private func items(for location: Location) async throws -> [FileItem] {
        switch location {
        case .folder(let url):
            return try await fileSystem.list(url, showHidden: window.showHidden)
        case .recents:
            try await recentsStore.load()
            return await makeItems(try await recentsStore.resolvedURLs())
        case .starred:
            try await collectionsStore.load()
            return await makeItems(try await collectionsStore.resolvedURLs(starred: true))
        case .pinned:
            try await collectionsStore.load()
            return await makeItems(try await collectionsStore.resolvedURLs(starred: false))
        case .tag(let tagName):
            return try await searchService.search(tag: tagName, showHidden: window.showHidden)
        case .search(let query):
            return try await searchService.search(query, showHidden: window.showHidden)
        case .smartFolder(let savedSearch):
            return try await searchService.search(savedSearch.query, showHidden: window.showHidden)
        }
    }

    func makeItems(_ urls: [URL]) async -> [FileItem] {
        await Task.detached(priority: .utility) {
            urls.compactMap { try? FileItem(url: $0) }
        }.value
    }
}
