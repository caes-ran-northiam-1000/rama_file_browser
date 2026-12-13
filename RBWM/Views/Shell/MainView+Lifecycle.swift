import AppKit
import SwiftUI

@MainActor
extension MainView {
    struct LoadKey: Hashable {
        let tabID: UUID
        let location: Location
        let showHidden: Bool
    }

    struct DirectoryWatchKey: Hashable {
        let tabID: UUID
        let path: String?
    }

    struct VisibleLoadKey: Hashable {
        let primary: LoadKey
        let secondary: LoadKey?
    }

    struct DirectoryWatchPairKey: Hashable {
        let primary: DirectoryWatchKey
        let secondary: DirectoryWatchKey?
    }

    func attachPanePreferences<V: View>(to view: V) -> some View {
        view
            .onAppear(perform: restorePaneWidths)
            .onChange(of: sidebarWidth) { _, value in
                UserDefaults.standard.set(Double(value), forKey: "rbwm.sidebarWidth")
            }
            .onChange(of: panelWidth) { _, value in
                UserDefaults.standard.set(Double(value), forKey: "rbwm.panelWidth")
            }
    }

    func attachDisplayPreferences<V: View>(to view: V) -> some View {
        view
            .onChange(of: storedShowHidden) { _, value in window.showHidden = value }
            .onChange(of: window.showHidden) { _, value in storedShowHidden = value }
            .onChange(of: storedCardSize) { _, value in
                window.cardSize = CardSizePreset(rawValue: value) ?? .medium
            }
            .onChange(of: storedCornerStyle) { _, value in
                window.cornerStyle = CornerStyle(rawValue: value) ?? .medium
            }
    }

    func attachLoadTask<V: View>(to view: V) -> some View {
        let primary = window.primaryTab
        let secondary = window.secondaryTab
        let key = VisibleLoadKey(
            primary: LoadKey(tabID: primary.id, location: primary.location, showHidden: window.showHidden),
            secondary: secondary.map {
                LoadKey(tabID: $0.id, location: $0.location, showHidden: window.showHidden)
            }
        )
        return view.task(id: key) {
            await load(primary)
            if let secondary {
                await load(secondary)
            }
        }
    }

    func attachActivityTask<V: View>(to view: V) -> some View {
        view.task(id: window.quickActionsOpen) {
            guard window.quickActionsOpen else { return }
            do {
                try await activityLog.load()
                recentActivity = await activityLog.entries
            } catch {
                storeNotice = error.localizedDescription
            }
        }
    }

    func attachDirectoryTask<V: View>(to view: V) -> some View {
        let primary = window.primaryTab
        let secondary = window.secondaryTab
        let key = DirectoryWatchPairKey(
            primary: DirectoryWatchKey(
                tabID: primary.id,
                path: folderURL(of: primary)?.standardizedFileURL.path
            ),
            secondary: secondary.map {
                DirectoryWatchKey(tabID: $0.id, path: folderURL(of: $0)?.standardizedFileURL.path)
            }
        )
        return view
            .task(id: key) {
                if let folder = folderURL(of: primary) {
                    startDirectoryWatching(folder, tabID: primary.id)
                } else {
                    stopDirectoryWatching()
                }
                if let secondary, let folder = folderURL(of: secondary) {
                    startSecondaryDirectoryWatching(folder, tabID: secondary.id)
                } else {
                    stopSecondaryDirectoryWatching()
                }
            }
            .onDisappear {
                stopDirectoryWatching()
                stopSecondaryDirectoryWatching()
            }
    }

    func attachCommentsTask<V: View>(to view: V, current: TabModel) -> some View {
        view.task(id: folderURL(of: current)?.path) {
            guard FeatureFlags.commentsEnabled else {
                commentedItemNames = []
                commentCounts = [:]
                return
            }
            guard let folder = folderURL(of: current) else {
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

    private func restorePaneWidths() {
        let defaults = UserDefaults.standard
        let savedSidebarWidth = defaults.double(forKey: "rbwm.sidebarWidth")
        let savedPanelWidth = defaults.double(forKey: "rbwm.panelWidth")
        if savedSidebarWidth > 0 {
            sidebarWidth = CGFloat(savedSidebarWidth).clamped(to: Metrics.sidebarRange)
        }
        if savedPanelWidth > 0 {
            panelWidth = CGFloat(savedPanelWidth).clamped(to: Metrics.inspectorRange)
        }
    }

    private func startDirectoryWatching(_ folder: URL, tabID: UUID) {
        directoryWatcher.start(watching: folder) { [self] in
            Task { @MainActor [self] in
                self.scheduleDirectoryRefresh(for: folder, tabID: tabID)
            }
        }
    }

    private func scheduleDirectoryRefresh(for folder: URL, tabID: UUID) {
        directoryRefreshTask?.cancel()
        directoryRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let tab = window.tabs.first(where: { $0.id == tabID }) else { return }
            await load(tab, recordRecent: false)
            guard !Task.isCancelled else { return }
            await refreshComments(for: folder)
        }
    }


    private func startSecondaryDirectoryWatching(_ folder: URL, tabID: UUID) {
        secondaryDirectoryWatcher.start(watching: folder) { [self] in
            Task { @MainActor [self] in
                scheduleSecondaryDirectoryRefresh(for: folder, tabID: tabID)
            }
        }
    }

    private func scheduleSecondaryDirectoryRefresh(for folder: URL, tabID: UUID) {
        secondaryDirectoryRefreshTask?.cancel()
        secondaryDirectoryRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let tab = window.tabs.first(where: { $0.id == tabID }) else { return }
            await load(tab, recordRecent: false)
            guard !Task.isCancelled else { return }
            if window.activeTabID == tabID {
                await refreshComments(for: folder)
            }
        }
    }

    private func stopSecondaryDirectoryWatching() {
        secondaryDirectoryRefreshTask?.cancel()
        secondaryDirectoryRefreshTask = nil
        secondaryDirectoryWatcher.stop()
    }

    private func stopDirectoryWatching() {
        directoryRefreshTask?.cancel()
        directoryRefreshTask = nil
        directoryWatcher.stop()
    }

    func handleOpenURLs(_ notification: Notification) {
        guard let urls = notification.object as? [URL], let firstURL = urls.first else { return }
        let isSingleDirectory = urls.count == 1 &&
            (try? firstURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if isSingleDirectory {
            selectedTab.navigate(to: .folder(firstURL))
        } else {
            for url in urls {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
