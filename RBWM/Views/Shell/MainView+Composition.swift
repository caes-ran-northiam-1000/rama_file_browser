import AppKit
import SwiftUI

@MainActor
extension MainView {
    // The view is deliberately composed in small computed properties. Keeping
    // each modifier group behind an opaque View boundary avoids pathological
    // SwiftUI type-checking in this large window container.
    var finalBrowserView: some View {
        dialogBrowserView
            .environment(\.rbwmTextScale, TextSize(rawValue: textSizeRaw)?.scale ?? 1)
    }

    private var dialogBrowserView: some View {
        attachDialogs(to: openEventBrowserView)
    }

    private var openEventBrowserView: some View {
        attachOpenEvents(to: storeEventBrowserView)
    }

    private var storeEventBrowserView: some View {
        attachStoreEvents(to: displayEventBrowserView)
    }

    private var displayEventBrowserView: some View {
        attachDisplayEvents(to: navigationEventBrowserView)
    }

    private var navigationEventBrowserView: some View {
        attachNavigationEvents(to: commentsTaskBrowserView)
    }

    private var commentsTaskBrowserView: some View {
        attachCommentsTask(to: directoryTaskBrowserView, current: selectedTab)
    }

    private var directoryTaskBrowserView: some View {
        attachDirectoryTask(to: activityTaskBrowserView)
    }

    private var activityTaskBrowserView: some View {
        attachActivityTask(to: loadTaskBrowserView)
    }

    private var loadTaskBrowserView: some View {
        attachLoadTask(to: preferenceBrowserView)
    }

    private var preferenceBrowserView: some View {
        attachDisplayPreferences(to: attachPanePreferences(to: geometryBrowserView))
    }

    private var geometryBrowserView: some View {
        browserLayout
    }

    private var browserLayout: some View {
        let current = selectedTab
        return VStack(spacing: 0) {
            StoreNoticeBanner(message: storeNotice)
            if let operationProgress = fileOperationCenter.progress {
                FileOperationBanner(
                    progress: operationProgress,
                    onCancel: { fileOperationCenter.cancelCurrent() },
                    onDismiss: { fileOperationCenter.dismiss() }
                )
            }
            TabBar(
                tabs: window.tabs,
                selectedID: window.activeTabID,
                gitStatus: nil,
                onSelect: { window.selectTab($0) },
                onNew: addTab,
                onClose: closeTab
            )
            Divider()
            HStack(spacing: 0) {
                if window.showSidebar {
                    ResizablePane(width: $sidebarWidth, range: Metrics.sidebarRange, handleEdge: .trailing) {
                        SidebarView(
                            current: current.location,
                            savedSearches: savedSearches,
                            onSelect: { location in
                                current.navigate(to: location)
                                if case .smartFolder(let savedSearch) = location {
                                    current.filters = savedSearch.filters
                                }
                            },
                            onDeleteSavedSearch: deleteSavedSearch,
                            onDropIntoFavorite: { urls, folder in transfer(urls, into: folder, in: current) }
                        )
                    }
                }
                Group {
                    if let secondary = window.secondaryTab {
                        HStack(spacing: 0) {
                            browserContentArea(for: primaryTab, pane: .primary)
                            Divider()
                            browserContentArea(for: secondary, pane: .secondary)
                        }
                    } else {
                        browserContentArea(for: primaryTab, pane: .primary)
                    }
                }
                if let panel = window.rightPanel {
                    ResizablePane(width: $panelWidth, range: Metrics.inspectorRange, handleEdge: .leading) {
                        RightPanels(
                            panel: panel,
                            selectedItem: selectedItems(in: current).first,
                            folderURL: window.inspectedFolderURL ?? folderURL(of: current),
                            onToggleTag: { url, color, isApplied in
                                updateTag(color, on: url, isApplied: isApplied, in: current)
                            }
                        )
                    }
                }
            }
        }
        .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
        .task { await loadSavedSearches() }
        .onChange(of: current.location) { _, _ in window.inspectedFolderURL = nil }
        .onChange(of: current.selection) { _, selection in
            if !selection.isEmpty { window.inspectedFolderURL = nil }
        }
        .onChange(of: window.selectedTabID) { _, _ in window.inspectedFolderURL = nil }
        .onChange(of: window.secondaryTabID) { _, _ in window.inspectedFolderURL = nil }
        .onChange(of: window.activePane) { _, _ in window.inspectedFolderURL = nil }
        .onChange(of: window.activeTabID) { _, _ in window.inspectedFolderURL = nil }
        .overlay(alignment: .topTrailing) {
            if window.quickActionsOpen {
                QuickActionsPanel(
                    selectedURLs: selectedItems(in: current).map(\.url),
                    customActions: Self.loadCustomQuickActions(from: storedQuickActionsJSON),
                    recentActivity: recentActivity,
                    onClose: { window.quickActionsOpen = false },
                    onOpenTerminal: {
                        guard FeatureFlags.terminalEnabled else { return }
                        window.terminalOpen = true
                        window.quickActionsOpen = false
                    },
                    onRunCustomAction: { runQuickAction($0, in: current) },
                    onBatchRename: { beginBatchRename(in: current) },
                    onClearActivity: clearActivityHistory
                )
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .shadow(radius: 16)
                .padding(.top, 42)
                .padding(.trailing, 12)
                .zIndex(10)
            }
        }
    }

    private func browserContentArea(for tab: TabModel, pane: BrowserPane) -> some View {
        ContentArea(
            tab: tab,
            window: window,
            cardSize: window.cardSize,
            gitStatus: nil,
            commentedNames: commentedItemNames,
            onOpen: { open($0, in: tab) },
            onRefresh: { Task { await load(tab, recordRecent: false) } },
            onSearch: { performSearch($0, scope: $1, naturalLanguage: $2, in: tab) },
            onSaveSearch: { saveCurrentSearch(named: $0, in: tab) },
            onFocus: { window.focus(pane) },
            onToggleDualPane: {
                window.focus(pane)
                toggleDualPane()
            },
            minimumContentWidth: window.dualPaneEnabled ? 280 : Metrics.contentMinWidth,
            paneAccessibilityIdentifier: pane == .primary ? "content.pane.primary" : "content.pane.secondary",
            onNewFolder: { beginCreateFolder(in: folderURL(of: tab), tab: tab) },
            onAction: { handle($0, action: $1, in: tab) },
            onBackgroundAction: { handleBackgroundAction($0, in: $1, tab: tab) },
            onDrop: { urls, folder in transfer(urls, into: folder, in: tab) }
        )
    }

    private func attachNavigationEvents<V: View>(to view: V) -> some View {
        view
            .onReceive(NotificationCenter.default.publisher(for: .rbwmNewTab)) { _ in addTab() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmCloseTab)) { _ in closeTab(window.activeTabID) }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmReopenTab)) { _ in
                _ = window.restoreRecentlyClosed()
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmNewFolder)) { _ in
                isNewFolderPresented = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmRefresh)) { _ in
                Task { await load(selectedTab, recordRecent: false) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmGoHome)) { _ in
                selectedTab.navigate(to: .folder(FileManager.default.homeDirectoryForCurrentUser))
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmGoUp)) { _ in selectedTab.goUp() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmGoRecents)) { _ in
                selectedTab.navigate(to: .recents)
            }
    }

    private func attachDisplayEvents<V: View>(to view: V) -> some View {
        view
            .onReceive(NotificationCenter.default.publisher(for: .rbwmToggleSidebar)) { _ in window.showSidebar.toggle() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmTogglePathBar)) { _ in window.showPathBar.toggle() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmSetViewMode)) { notification in
                if let viewMode = notification.object as? ViewMode {
                    selectedTab.viewMode = viewMode
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmZoomIn)) { _ in
                let newSize = window.cardSize.larger
                window.cardSize = newSize
                storedCardSize = newSize.rawValue
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmZoomOut)) { _ in
                let newSize = window.cardSize.smaller
                window.cardSize = newSize
                storedCardSize = newSize.rawValue
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmToggleTerminal)) { _ in
                if FeatureFlags.terminalEnabled { window.terminalOpen.toggle() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmToggleQuickActions)) { _ in
                window.quickActionsOpen.toggle()
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmToggleInfo)) { _ in
                window.rightPanel = window.rightPanel == .info ? nil : .info
            }
    }

    private func attachStoreEvents<V: View>(to view: V) -> some View {
        view
            .onChange(of: window.tabs.map(\.snapshot)) { _, _ in window.persistSession() }
            .onChange(of: window.selectedTabID) { _, _ in window.persistSession() }
            .onChange(of: window.secondaryTabID) { _, _ in window.persistSession() }
            .onChange(of: window.dualPaneEnabled) { _, _ in window.persistSession() }
            .onChange(of: window.activePane) { _, _ in window.persistSession() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmCommentsChanged)) { _ in
                Task { await refreshComments(for: folderURL(of: selectedTab)) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreCollectionsChanged)) { _ in
                Task { await reloadCollectionIfVisible(in: selectedTab) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreRecentsChanged)) { _ in
                Task {
                    if case .recents = selectedTab.location {
                        await load(selectedTab, recordRecent: false)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreActivityChanged)) { _ in
                Task { recentActivity = await activityLog.entries }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreSavedSearchesChanged)) { _ in
                Task { await loadSavedSearches() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmUndoFailed)) { notification in
                if let message = notification.object as? String {
                    showErrorMessage("Undo could not be completed: \(message)")
                }
            }
    }

    private func attachOpenEvents<V: View>(to view: V) -> some View {
        view
            .onReceive(NotificationCenter.default.publisher(for: .rbwmOpenFolder)) { _ in presentOpenPanel() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmOpenURLs)) { notification in
                handleOpenURLs(notification)
            }
    }

    private func attachDialogs<V: View>(to view: V) -> some View {
        attachBatchRenameDialog(to: attachErrorDialog(
            to: attachTrashDialog(to: attachRenameDialog(to: attachCreateDialogs(to: view)))
        ))
    }

    private func attachCreateDialogs<V: View>(to view: V) -> some View {
        view
            .alert("New Folder", isPresented: $isNewFolderPresented) {
                TextField("Folder name", text: $newFolderName)
                Button("Create") { createFolder() }
                Button("Cancel", role: .cancel) { pendingCreateFolderURL = nil }
            } message: {
                Text("Create a folder in the selected location.")
            }
            .alert("New File", isPresented: $isNewFilePresented) {
                TextField("File name", text: $newFileName)
                Button("Create") { createFile() }
                Button("Cancel", role: .cancel) { pendingCreateFolderURL = nil }
            } message: {
                Text("Create an empty file in the current location.")
            }
    }

    private func attachRenameDialog<V: View>(to view: V) -> some View {
        view.alert("Rename Item", isPresented: $isRenamePresented) {
            TextField("Name", text: $renameName)
            Button("Rename") { renameItem() }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        } message: {
            Text("The new name must be unique in this folder.")
        }
    }

    private func attachTrashDialog<V: View>(to view: V) -> some View {
        view.confirmationDialog(
            "Move \(pendingTrash?.name ?? "item") to the Bin?",
            isPresented: $isTrashConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Move to Bin", role: .destructive) { trashItem() }
            Button("Cancel", role: .cancel) { pendingTrash = nil }
        } message: {
            Text("RBWM will use the macOS Bin. It will not permanently delete this item.")
        }
    }

    private func attachErrorDialog<V: View>(to view: V) -> some View {
        view.alert("RBWM", isPresented: $isErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "An unexpected error occurred.")
        }
    }

    private func attachBatchRenameDialog<V: View>(to view: V) -> some View {
        view.sheet(isPresented: $isBatchRenamePresented) {
            BatchRenameSheet(
                urls: batchRenameURLs,
                onCancel: { batchRenameURLs = [] },
                onApply: { options in
                    applyBatchRename(options)
                }
            )
        }
    }

    private func applyBatchRename(_ options: BatchRenameOptions) {
        guard let tabID = batchRenameTabID,
              let targetTab = window.tabs.first(where: { $0.id == tabID }) else {
            showErrorMessage("The original tab is no longer available.")
            return
        }
        performBatchRename(batchRenameURLs, options: options, in: targetTab)
        batchRenameURLs = []
        batchRenameTabID = nil
    }

}
