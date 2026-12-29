import AppKit
import SwiftUI

@MainActor
extension MainView {
    struct LoadKey: Hashable {
        let primaryTabID: UUID
        let primaryLocation: Location
        let secondaryTabID: UUID?
        let secondaryLocation: Location?
        let showHidden: Bool
        let primarySearchActive: Bool
        let secondarySearchActive: Bool
        let workspaceRevision: Int
    }
    struct DirectoryWatchKey: Hashable {
        let primaryTabID: UUID
        let primaryPath: String?
        let secondaryTabID: UUID?
        let secondaryPath: String?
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
        let primary = window.activeTab
        let secondary = window.secondaryPane
        let key = LoadKey(
            primaryTabID: primary.id,
            primaryLocation: primary.location,
            secondaryTabID: secondary?.id,
            secondaryLocation: secondary?.location,
            showHidden: window.showHidden,
            primarySearchActive: toolbarSearchModel != nil,
            secondarySearchActive: secondaryToolbarSearchModel != nil,
            workspaceRevision: window.workspaceRevision
        )
        return view.task(id: key) {
            if toolbarSearchModel == nil {
                await restoreViewProfile(for: primary)
                await load(primary)
            }
            if let secondary, secondaryToolbarSearchModel == nil {
                await restoreViewProfile(for: secondary)
                await load(secondary)
            }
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
        let primary = window.activeTab
        let secondary = window.secondaryPane
        let primaryFolder = folderURL(of: primary)
        let secondaryFolder = secondary.flatMap { folderURL(of: $0) }
        let key = DirectoryWatchKey(
            primaryTabID: primary.id,
            primaryPath: primaryFolder?.standardizedFileURL.path,
            secondaryTabID: secondary?.id,
            secondaryPath: secondaryFolder?.standardizedFileURL.path
        )
        return view
            .task(id: key) {
                guard let primaryFolder else {
                    stopDirectoryWatching()
                    return
                }
                startDirectoryWatching(primaryFolder)
                if let secondaryFolder {
                    startSecondaryDirectoryWatching(secondaryFolder)
                } else {
                    stopSecondaryDirectoryWatching()
                }
                let stream = await FileSystemChangeCoordinator.shared.events()
                for await event in stream {
                    guard !Task.isCancelled else { break }
                    if event.directory.standardizedFileURL == primaryFolder.standardizedFileURL {
                        scheduleDirectoryRefresh(for: primaryFolder, tabID: primary.id)
                    }
                    if let secondary, let secondaryFolder,
                       event.directory.standardizedFileURL == secondaryFolder.standardizedFileURL {
                        scheduleDirectoryRefresh(for: secondaryFolder, tabID: secondary.id, isSecondary: true)
                    }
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

    private func startDirectoryWatching(_ folder: URL) {
        directoryWatcher.start(watching: folder) {
            Task {
                await FileSystemChangeCoordinator.shared.publish(folder, source: "filesystem watcher")
            }
        }
        startDirectoryPolling(folder)
    }

    /// Rechecks small local folders frequently, but backs off on removable and network volumes
    /// to avoid repeatedly touching slow external metadata servers.
    private func startDirectoryPolling(_ folder: URL) {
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

    private func startSecondaryDirectoryWatching(_ folder: URL) {
        secondaryDirectoryWatcher.start(watching: folder) {
            Task {
                await FileSystemChangeCoordinator.shared.publish(folder, source: "secondary-pane watcher")
            }
        }
        secondaryDirectoryPollTask?.cancel()
        secondaryDirectoryPollTask = Task { @MainActor in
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
                    await FileSystemChangeCoordinator.shared.publish(folder, source: "secondary-pane fingerprint")
                }
            }
        }
    }

    private func stopSecondaryDirectoryWatching() {
        secondaryDirectoryRefreshTask?.cancel()
        secondaryDirectoryRefreshTask = nil
        secondaryDirectoryPollTask?.cancel()
        secondaryDirectoryPollTask = nil
        secondaryDirectoryWatcher.stop()
    }

    private func scheduleDirectoryRefresh(for folder: URL, tabID: UUID, isSecondary: Bool = false) {
        let task = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            guard !Task.isCancelled,
                  let tab = window.tab(withID: tabID),
                  folderURL(of: tab)?.standardizedFileURL == folder.standardizedFileURL else { return }
            await load(tab, recordRecent: false)
            guard !Task.isCancelled else { return }
            if !isSecondary {
                await refreshComments(for: folder)
                await refreshGitStatus(for: tab)
            }
        }
        if isSecondary {
            secondaryDirectoryRefreshTask?.cancel()
            secondaryDirectoryRefreshTask = task
        } else {
            directoryRefreshTask?.cancel()
            directoryRefreshTask = task
        }
    }

    private func stopDirectoryWatching() {
        directoryRefreshTask?.cancel()
        directoryRefreshTask = nil
        directoryPollTask?.cancel()
        directoryPollTask = nil
        directoryWatcher.stop()
        stopSecondaryDirectoryWatching()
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
