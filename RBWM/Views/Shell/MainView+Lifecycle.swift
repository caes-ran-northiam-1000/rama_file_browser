import AppKit
import SwiftUI

@MainActor
extension MainView {
    struct LoadKey: Hashable {
        let tabID: UUID
        let location: Location
        let showHidden: Bool
        let streamingSearchActive: Bool
        let workspaceRevision: Int
    }
    struct DirectoryWatchKey: Hashable {
        let tabID: UUID
        let path: String?
    }

    struct GitRefreshKey: Hashable {
        let tabID: UUID
        let path: String?
        let enabled: Bool
    }

    func attachLayoutPreferences<V: View>(to view: V) -> some View {
        view
            .onAppear(perform: restoreLayoutWidths)
            .onChange(of: panelWidth) { _, value in UserDefaults.standard.set(Double(value), forKey: "rbwm.panelWidth") }
    }

    func attachDisplayPreferences<V: View>(to view: V) -> some View {
        view
            .onChange(of: storedShowHidden) { _, value in window.showHidden = value }
            .onChange(of: window.showHidden) { _, value in storedShowHidden = value }
            .onChange(of: storedCardSize) { _, value in window.cardSize = CardSizePreset(rawValue: value) ?? .medium }
            .onChange(of: storedCornerStyle) { _, value in window.cornerStyle = CornerStyle(rawValue: value) ?? .medium }
    }

    func attachLoadTask<V: View>(to view: V) -> some View {
        let tab = selectedTab
        let key = LoadKey(
            tabID: tab.id,
            location: tab.location,
            showHidden: window.showHidden,
            streamingSearchActive: toolbarSearchModel != nil,
            workspaceRevision: window.workspaceRevision
        )
        return view.task(id: key) {
            guard toolbarSearchModel == nil else { return }
            await load(tab)
        }
    }

    func attachGitTask<V: View>(to view: V) -> some View {
        let tab = selectedTab
        let key = GitRefreshKey(
            tabID: tab.id,
            path: folderURL(of: tab)?.standardizedFileURL.path,
            enabled: FeatureFlags.gitEnabled
        )
        return view
            .task(id: key) {
                await refreshGitStatus(for: tab)
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmGitStatusChanged)) { _ in
                Task { await refreshGitStatus(for: selectedTab) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmGitSettingsChanged)) { _ in
                Task { await refreshGitStatus(for: selectedTab) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmFolderContentsChanged)) { notification in
                guard let changedFolder = notification.object as? URL,
                      let activeFolder = folderURL(of: selectedTab),
                      changedFolder.standardizedFileURL == activeFolder.standardizedFileURL else { return }
                Task { await refreshGitStatus(for: selectedTab) }
            }
    }

    func attachActivityTask<V: View>(to view: V) -> some View {
        view.task(id: window.quickActionsOpen) {
            guard window.quickActionsOpen else { return }
            do {
                try await activityLog.load()
                recentActivity = await activityLog.entries
            } catch { storeNotice = error.localizedDescription }
        }
    }

    func attachDirectoryTask<V: View>(to view: V) -> some View {
        let tab = selectedTab
        let key = DirectoryWatchKey(tabID: tab.id, path: folderURL(of: tab)?.standardizedFileURL.path)
        return view
            .task(id: key) {
                guard let folder = folderURL(of: tab) else {
                    stopDirectoryWatching()
                    return
                }
                startDirectoryWatching(folder, tabID: tab.id)
                let stream = await FileSystemChangeCoordinator.shared.events()
                for await event in stream {
                    guard !Task.isCancelled else { break }
                    guard event.directory.standardizedFileURL == folder.standardizedFileURL else { continue }
                    scheduleDirectoryRefresh(for: folder, tabID: tab.id)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmFolderContentsChanged)) { notification in
                guard let folder = notification.object as? URL else { return }
                Task {
                    await FileSystemChangeCoordinator.shared.publish(folder, source: "application operation")
                }
            }
            .onDisappear { stopDirectoryWatching() }
    }

    func attachCommentsTask<V: View>(to view: V, current: TabModel) -> some View {
        view.task(id: folderURL(of: current)?.path) {
            guard FeatureFlags.commentsEnabled, let folder = folderURL(of: current) else {
                commentedItemNames = []
                commentCounts = [:]
                return
            }
            do {
                commentCounts = try await commentsIndex.commentCounts(in: folder)
                commentedItemNames = Set(commentCounts.keys)
            } catch {
                commentCounts = [:]
                commentedItemNames = []
            }
        }
    }

    private func restoreLayoutWidths() {
        let defaults = UserDefaults.standard
        let savedPanelWidth = defaults.double(forKey: "rbwm.panelWidth")
        if savedPanelWidth > 0 { panelWidth = CGFloat(savedPanelWidth).clamped(to: Metrics.inspectorRange) }
    }

    private func startDirectoryWatching(_ folder: URL, tabID: UUID) {
        directoryWatcher.start(watching: folder) {
            Task {
                await FileSystemChangeCoordinator.shared.publish(folder, source: "filesystem watcher")
            }
        }
        startDirectoryPolling(folder, tabID: tabID)
    }

    /// Rechecks small local folders frequently, but backs off on removable and network volumes
    /// to avoid repeatedly touching slow external metadata servers.
    private func startDirectoryPolling(_ folder: URL, tabID: UUID) {
        directoryPollTask?.cancel()
        directoryPollTask = Task { @MainActor in
            let profile = await DirectoryFingerprint.pollingProfile(for: folder)
            var last = await DirectoryFingerprint.compute(
                folder,
                showHidden: window.showHidden,
                maximumEntries: profile.entryLimit
            )
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: profile.intervalNanoseconds) } catch { return }
                let current = await DirectoryFingerprint.compute(
                    folder,
                    showHidden: window.showHidden,
                    maximumEntries: profile.entryLimit
                )
                guard !Task.isCancelled else { return }
                if let current, current != last {
                    last = current
                    await FileSystemChangeCoordinator.shared.publish(folder, source: "adaptive fingerprint")
                }
            }
        }
    }

    private func scheduleDirectoryRefresh(for folder: URL, tabID: UUID) {
        directoryRefreshTask?.cancel()
        directoryRefreshTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            guard !Task.isCancelled,
                  let tab = window.tabs.first(where: { $0.id == tabID }),
                  folderURL(of: tab)?.standardizedFileURL == folder.standardizedFileURL else { return }
            await load(tab, recordRecent: false)
            guard !Task.isCancelled else { return }
            await refreshComments(for: folder)
            await refreshGitStatus(for: tab)
        }
    }

    private func stopDirectoryWatching() {
        directoryRefreshTask?.cancel()
        directoryRefreshTask = nil
        directoryPollTask?.cancel()
        directoryPollTask = nil
        directoryWatcher.stop()
    }

    func handleOpenURLs(_ notification: Notification) {
        guard let urls = notification.object as? [URL], let firstURL = urls.first else { return }
        // Checking whether the URL is a folder reads the disk, so the decision is made off the main actor.
        Task {
            let isFirstFolder = await Self.isFolder(firstURL)
            let isSingleFolder = urls.count == 1 && isFirstFolder
            if isSingleFolder {
                selectedTab.navigate(to: .folder(firstURL))
            } else {
                for url in urls { NSWorkspace.shared.open(url) }
            }
        }
    }

    private static func isFolder(_ url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.value
    }
}
