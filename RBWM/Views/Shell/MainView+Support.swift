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
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-rbwmTestRecoveryExportPath"),
           arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            do {
                try SessionRecoveryCopyWriter.write(data, to: destination)
            } catch {
                showError(error)
            }
            return
        }
        #endif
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
            gitStatus = try await GitRepositoryStateBroker.shared.status(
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
        guard let tab = window.tab(withID: id) else { return }
        await load(tab, recordRecent: false)
    }

    func isLocalFolder(_ tab: TabModel) -> Bool {
        if case .folder = tab.location { return true }
        return false
    }

    func selectedItems(in tab: TabModel) -> [FileItem] {
        let visibleItems = tab.items.filter { tab.selection.contains($0.id) }
        let visibleIDs = Set(visibleItems.map(\.id))
        let additionalURLs = tab.selection
            .subtracting(visibleIDs)
            .sorted {
                $0.standardizedFileURL.path.localizedStandardCompare($1.standardizedFileURL.path)
                    == .orderedAscending
            }
        let additionalItems = additionalURLs.compactMap { try? FileItem(url: $0) }
        return visibleItems + additionalItems
    }

    func restoreViewProfile(for tab: TabModel) async {
        guard case .folder(let folder) = tab.location,
              !tab.hasRestoredViewProfile(for: folder) else { return }
        do {
            guard let profile = try await ViewProfileStore.shared.profile(for: folder) else {
                tab.markViewProfileRestored(for: folder)
                return
            }
            tab.viewMode = profile.viewMode
            tab.sortKey = profile.sortKey
            tab.sortAscending = profile.sortAscending
            tab.filters = profile.filters
            tab.markViewProfileRestored(for: folder)
        } catch {
            storeNotice = error.localizedDescription
        }
    }

    func folderURL(of tab: TabModel) -> URL? {
        switch tab.location {
        case .folder(let url): url
        case .search(let query): query.root
        case .pinned, .recents:
            selectedItems(in: tab).first?.url.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        }
    }
}
