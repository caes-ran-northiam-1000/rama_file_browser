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
            .environment(\.rbwmFontFace, mainFontFace)
            .environment(\.font, MainFontCatalog.font(faceName: mainFontFace, size: 13))
            .environment(FolderColorStore.shared)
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
        attachCommentsTask(to: gitTaskBrowserView, current: selectedTab)
    }

    private var gitTaskBrowserView: some View {
        attachGitTask(to: directoryTaskBrowserView)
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
        attachDisplayPreferences(to: attachLayoutPreferences(to: geometryBrowserView))
    }

    private var geometryBrowserView: some View {
        browserLayout
    }

    private var browserLayout: some View {
        let current = selectedTab
        return VStack(spacing: 0) {
            StoreNoticeBanner(
                message: window.sessionRecoveryNotice ?? storeNotice,
                onExportRecovery: window.sessionRecoveryData == nil ? nil : exportSessionRecoveryCopy
            )
            if let operationProgress = fileOperationCenter.progress {
                FileOperationBanner(
                    progress: operationProgress,
                    onCancel: { fileOperationCenter.cancelCurrent() },
                    onDismiss: { fileOperationCenter.dismiss() }
                )
            }
            if window.showToolbar {
                TabBar(
                    toolbar: browserToolbar(for: current),
                    canGoBack: !current.backStack.isEmpty,
                    canGoForward: !current.forwardStack.isEmpty,
                    onBack: { current.goBack() },
                    onForward: { current.goForward() },
                    showSidebar: window.showSidebar,
                    onToggleSidebar: { window.showSidebar.toggle() }
                )
            }
            BrowserTabStrip(
                window: window,
                onNewTab: addTab,
                onClose: closeTab,
                onReopen: { _ = window.restoreRecentlyClosed() }
            )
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
                browserContentArea(for: current)
                if let panel = window.rightPanel {
                    ResizablePane(width: $panelWidth, range: Metrics.inspectorRange, handleEdge: .leading) {
                        RightPanels(
                            panel: panel,
                            selectedItem: selectedItems(in: current).first,
                            folderURL: window.inspectedFolderURL ?? folderURL(of: current),
                            onClose: { window.rightPanel = nil }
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
        .onChange(of: window.selectedTabID) { _, _ in
            window.inspectedFolderURL = nil
            toolbarSearchModel = nil
        }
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
            if window.showingOptionsPanel {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        window.showingOptionsPanel = false
                    }
                    .overlay(alignment: .topTrailing) {
                        OptionsPanel(
                            isShowing: $window.showingOptionsPanel,
                            window: window,
                            tab: current,
                            onUp: { current.goUp() },
                            onHome: { current.navigate(to: .folder(FileManager.default.homeDirectoryForCurrentUser)) },
                            onRefresh: { Task { await load(current, recordRecent: false) } },
                            onNewFolder: { beginCreateFolder(in: folderURL(of: current), tab: current) },
                            onOpenFolderInTerminal: { openFolderInTerminal(in: current) },
                            openSearch: {
                                NotificationCenter.default.post(name: .rbwmFocusSearch, object: nil)
                            },
                            canSaveCurrentSearch: {
                                if case .search = current.location { return true }
                                return false
                            }(),
                            onSaveSearch: { saveCurrentSearch(named: $0, in: current) }
                        )
                        .padding(.trailing, 20)
                        .padding(.top, 60)
                        .zIndex(100)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(99)
            }
        }
        .focusedValue(\.searchRootURL, folderURL(of: current))
        .focusedValue(\.windowActions, WindowActions(
            newTab: addTab,
            closeTab: {
                if window.tabs.count > 1 {
                    closeTab(window.activeTabID)
                } else {
                    dismiss()
                }
            },
            reopenTab: { _ = window.restoreRecentlyClosed() },
            selectNextTab: { window.selectAdjacentTab(by: 1) },
            selectPreviousTab: { window.selectAdjacentTab(by: -1) },
            newFolder: { beginCreateFolder(in: folderURL(of: current), tab: current) },
            refresh: { Task { await load(current, recordRecent: false) } },
            goHome: { current.navigate(to: .folder(FileManager.default.homeDirectoryForCurrentUser)) },
            goUp: { current.goUp() },
            goRecents: { current.navigate(to: .recents) },
            toggleSidebar: { window.showSidebar.toggle() },
            togglePathBar: { window.showPathBar.toggle() },
            setViewMode: { current.viewMode = $0 },
            zoomIn: { window.cardSize = window.cardSize.larger },
            zoomOut: { window.cardSize = window.cardSize.smaller },
            toggleTerminal: { window.terminalOpen.toggle() },
            toggleQuickActions: { window.quickActionsOpen.toggle() },
            toggleInfo: { window.rightPanel = window.rightPanel == .info ? nil : .info },
            openFolder: { presentOpenPanel() },
            openSearchWindow: { naturalLanguage in
                openWindow(value: SearchWindow(
                    root: folderURL(of: current) ?? FileManager.default.homeDirectoryForCurrentUser,
                    naturalLanguage: naturalLanguage
                ))
            },
            perform: { performBrowserCommand($0, in: current) }
        ))
    }

    private func browserContentArea(for tab: TabModel) -> some View {
        ContentArea(
            tab: tab,
            window: window,
            cardSize: window.cardSize,
            gitStatus: gitStatus,
            commentedNames: commentedItemNames,
            onOpen: { open($0, in: tab) },
            onRefresh: { Task { await load(tab, recordRecent: false) } },
            onSearch: { text, scope, naturalLanguage in
                handleToolbarSearch(text, scope: scope, naturalLanguage: naturalLanguage, in: tab)
            },
            onAction: { handle($0, action: $1, in: tab) },
            onBackgroundAction: { handleBackgroundAction($0, in: $1, tab: tab) },
            onDrop: { urls, folder in transfer(urls, into: folder, in: tab) },
            toolbarSearchModel: $toolbarSearchModel
        )
    }

    private func browserToolbar(for tab: TabModel) -> BrowserToolbar {
        BrowserToolbar(
            tab: tab,
            window: window,
            onOpenSearchWindow: { naturalLanguage in
                openWindow(value: SearchWindow(
                    root: folderURL(of: tab) ?? FileManager.default.homeDirectoryForCurrentUser,
                    naturalLanguage: naturalLanguage
                ))
            },
            gitStatus: gitStatus
        )
    }

    private func handleToolbarSearch(
        _ text: String,
        scope: SearchScope,
        naturalLanguage: Bool,
        in tab: TabModel
    ) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let root = toolbarSearchModel?.root
                ?? folderURL(of: tab)
                ?? FileManager.default.homeDirectoryForCurrentUser
            if let model = toolbarSearchModel {
                model.query = text
                model.scope = scope
                model.naturalLanguage = naturalLanguage
            } else {
                let model = SearchModel(root: root, query: text)
                model.scope = scope
                model.naturalLanguage = naturalLanguage
                toolbarSearchModel = model
            }
        } else {
            toolbarSearchModel = nil
        }
        performSearch(text, scope: scope, naturalLanguage: naturalLanguage, in: tab)
    }

    private func attachNavigationEvents<V: View>(to view: V) -> some View {
        view
    }

    private func attachDisplayEvents<V: View>(to view: V) -> some View {
        view
    }

    private func attachStoreEvents<V: View>(to view: V) -> some View {
        view
            .onChange(of: window.tabs.map(\.snapshot)) { _, _ in window.persistSession() }
            .onChange(of: window.selectedTabID) { _, _ in window.persistSession() }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmCommentsChanged)) { _ in
                Task { await refreshComments(for: folderURL(of: selectedTab)) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreRecentsChanged)) { _ in
                Task {
                    if case .recents = selectedTab.location {
                        await load(selectedTab, recordRecent: false)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmStorePinnedItemsChanged)) { _ in
                Task {
                    if case .pinned = selectedTab.location {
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
                    showErrorMessage(String(localized: "Undo could not be completed: \(message)"))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rbwmUndoCompleted)) { _ in
                let tab = selectedTab
                Task {
                    await load(tab, recordRecent: false)
                    await refreshComments(for: folderURL(of: tab))
                    await refreshGitStatus(for: tab)
                }
            }
    }

    private func attachOpenEvents<V: View>(to view: V) -> some View {
        view
            .onReceive(NotificationCenter.default.publisher(for: .rbwmOpenURLs)) { notification in
                handleOpenURLs(notification)
            }
    }

    private func attachDialogs<V: View>(to view: V) -> some View {
        attachViewOptionsPopover(to: attachBatchRenameDialog(to: attachErrorDialog(
            to: attachTrashDialog(to: attachRenameDialog(to: attachCreateDialogs(to: view)))
        )))
    }

    private func attachViewOptionsPopover<V: View>(to view: V) -> some View {
        view.popover(isPresented: $window.showViewOptions) {
            ViewOptionsPopover(window: window, tab: selectedTab)
        }
    }

    private func attachCreateDialogs<V: View>(to view: V) -> some View {
        view
            .alert("New Folder", isPresented: $isNewFolderPresented) {
                TextField("Folder name", text: $newFolderName)
                Button("Create") { createFolder() }
                Button("Cancel", role: .cancel) {
                    pendingCreateFolderURL = nil
                    pendingFolderContentsURLs = []
                }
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
            .alert("Connect to Server", isPresented: $isConnectServerPresented) {
                TextField("smb://server/share", text: $serverAddress)
                Button("Connect") { connectToServer() }
                Button("Cancel", role: .cancel) { serverAddress = "" }
            } message: {
                Text("Enter a server address. Addresses without a scheme use SMB.")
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
            "Move \(pendingTrash.count == 1 ? pendingTrash[0].name : "\(pendingTrash.count) items") to the Bin?",
            isPresented: $isTrashConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Move to Bin", role: .destructive) { trashItem() }
            Button("Cancel", role: .cancel) { pendingTrash = [] }
        } message: {
            Text("RBWM will use the macOS Bin. It will not permanently delete these items.")
        }
        .confirmationDialog(
            "Permanently empty the macOS Trash?",
            isPresented: $isEmptyTrashConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Empty Trash", role: .destructive) { emptyTrash() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes trashed items from all mounted volumes and cannot be undone.")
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
            showErrorMessage(String(localized: "The original tab is no longer available."))
            return
        }
        performBatchRename(batchRenameURLs, options: options, in: targetTab)
        batchRenameURLs = []
        batchRenameTabID = nil
    }

}
