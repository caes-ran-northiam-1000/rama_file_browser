import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Activity, Quick Actions, Git/comment refresh and shared browser helpers.
@MainActor
extension MainView {
    // MARK: Helpers

    func exportSessionRecoveryCopy() {
        guard let data = window.sessionRecoveryData else {
            showErrorMessage(String(localized: "There is no preserved session recovery copy to export."))
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rama File Browser Session Recovery.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            do {
                try SessionRecoveryCopyWriter.write(data, to: destination)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in showErrorMessage(message) }
            }
        }
    }

    static func loadCustomQuickActions(from encoded: String) -> [QuickAction] {
        guard let data = encoded.data(using: .utf8),
              let actions = try? JSONDecoder().decode([QuickAction].self, from: data) else { return [] }
        return actions
    }

    func recordActivity(
        _ kind: ActivityEntry.Kind,
        _ text: String,
        at location: URL? = nil,
        details: String? = nil
    ) {
        Task {
            do {
                try await activityLog.record(kind, text, location: location, details: details)
                recentActivity = await activityLog.entries
            } catch {
                storeNotice = error.localizedDescription
            }
        }
    }

    func clearActivityHistory() {
        Task {
            do {
                try await activityLog.clear()
                recentActivity = []
            } catch {
                showError(error)
            }
        }
    }

    func runQuickAction(_ action: QuickAction, in tab: TabModel) {
        let urls = selectedItems(in: tab).map(\.url)
        Task {
            do {
                let output = try await QuickActionService().run(action, selectedURLs: urls, workingDirectory: folderURL(of: tab))
                alertMessage = output.isEmpty ? "\(action.name) completed successfully." : output
                isErrorPresented = true
                recordActivity(.quickAction, action.name)
            } catch {
                showError(error)
            }
        }
    }

    func showError(_ error: Error) {
        showErrorMessage(error.localizedDescription)
    }

    func showErrorMessage(_ message: String) {
        alertMessage = message
        isErrorPresented = true
    }

    @MainActor
    func refreshGitStatus(for tab: TabModel) async {
        guard FeatureFlags.gitEnabled, let folder = folderURL(of: tab) else {
            gitStatus = nil
            return
        }
        do {
            gitStatus = try await GitService().status(
                for: folder,
                overridePath: UserDefaults.standard.string(forKey: "rbwm.gitPathOverride")
            )
        } catch {
            gitStatus = nil
            if window.rightPanel == .git {
                storeNotice = error.localizedDescription
            }
        }
    }

    func refreshComments(for folder: URL?) async {
        guard let folder else {
            commentedItemNames = []
            commentCounts = [:]
            return
        }
        guard FeatureFlags.commentsEnabled else { return }
        do {
            commentCounts = try await commentsIndex.commentCounts(in: folder)
            commentedItemNames = Set(commentCounts.keys)
        } catch {
            commentCounts = [:]
            commentedItemNames = []
        }
    }

    func openFolderInTerminal(in tab: TabModel) {
        guard let folder = folderURL(of: tab) else {
            showErrorMessage(String(localized: "There is no local folder to open in Terminal."))
            return
        }
        Task {
            do {
                try await TerminalFolderLauncher().openFolder(at: folder)
            } catch {
                showError(error)
            }
        }
    }

    func loadSavedSearches() async {
        do {
            try await savedSearchStore.load()
            savedSearches = await savedSearchStore.searches
            if let notice = await savedSearchStore.notice { storeNotice = notice }
        } catch {
            storeNotice = error.localizedDescription
        }
    }

    func saveCurrentSearch(named name: String, in tab: TabModel) {
        guard case .search(let storedQuery) = tab.location else { return }
        let query = toolbarSearchModel.map { model in
            SearchQuery(
                text: model.query,
                scope: model.scope,
                root: storedQuery.root ?? model.root,
                naturalLanguage: model.scope == .global && model.naturalLanguage,
                searchContents: model.searchContents
            )
        } ?? storedQuery
        Task {
            do {
                _ = try await savedSearchStore.save(name: name, query: query, filters: tab.filters)
                savedSearches = await savedSearchStore.searches
            } catch {
                showError(error)
            }
        }
    }

    func deleteSavedSearch(_ savedSearch: SavedSearch) {
        Task {
            do {
                try await savedSearchStore.delete(id: savedSearch.id)
                savedSearches = await savedSearchStore.searches
                if case .smartFolder(let active) = selectedTab.location, active.id == savedSearch.id {
                    selectedTab.filters = FilterSet()
                    selectedTab.navigate(to: .folder(savedSearch.query.root ?? FileManager.default.homeDirectoryForCurrentUser))
                }
            } catch {
                showError(error)
            }
        }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open in RBWM"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            NotificationCenter.default.post(name: .rbwmOpenURLs, object: panel.urls)
        }
    }

    func refreshTab(id: UUID) async {
        guard let tab = window.tabs.first(where: { $0.id == id }) else { return }
        await load(tab, recordRecent: false)
    }

    func selectedItems(in tab: TabModel) -> [FileItem] {
        tab.items.filter { tab.selection.contains($0.id) }
    }

    func folderURL(of tab: TabModel) -> URL? {
        switch tab.location {
        case .folder(let url): url
        case .search(let query): query.root
        case .smartFolder(let savedSearch): savedSearch.query.root
        case .pinned, .recents:
            selectedItems(in: tab).first?.url.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        }
    }
}
