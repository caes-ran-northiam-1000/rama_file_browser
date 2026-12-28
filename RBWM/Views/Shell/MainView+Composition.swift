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
            .focusedValue(\.windowActions, makeWindowActions(for: selectedTab))
            .focusedValue(\.windowCommandAvailability, makeWindowCommandAvailability(for: selectedTab))
            .focusedValue(
                \.openQuickOpen,
                QuickOpenAction(id: quickOpenActionID) { isQuickOpenPresented = true }
            )
            .focusedValue(
                \.showOperationRecovery,
                OperationRecoveryAction(id: UUID()) {
                    Task {
                        await loadDurableOperationRecovery(showPrompt: false)
                        isDurableRecoveryPresented = true
                    }
                }
            )
            .sheet(isPresented: $isQuickOpenPresented) {
                QuickOpenPanel(
                    startingFolderURL: folderURL(of: selectedTab)
                        ?? FileManager.default.homeDirectoryForCurrentUser
                ) { url, isDirectory in
                    openQuickOpen(url, isDirectory: isDirectory, in: selectedTab)
                }
            }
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
        return browserStackView(for: current)
            .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
    }

    private func browserStackView(for current: TabModel) -> some View {
        return VStack(spacing: 0) {
            if isPinMeWindow {
                PinMeDashboardHeader(tab: current)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            browserTopControls(for: current)
            StoreNoticeBanner(
                message: combinedStoreNotice,
                onExportRecovery: window.sessionRecoveryData == nil ? nil : {
                    exportSessionRecoveryCopy()
                }
            )
            .accessibilityIdentifier("store.notice.banner")
            browserMainArea(for: current)
        }
        .onChange(of: current.location) { _, _ in window.inspectedFolderURL = nil }
        .onChange(of: current.selection) { _, selection in
            if !selection.isEmpty { window.inspectedFolderURL = nil }
        }
        .onChange(of: window.activeTab.snapshot) { _, snapshot in
            window.persistSession()
            syncPinnedTabSnapshot(snapshot)
        }
        .onChange(of: window.secondaryPane?.snapshot) { _, _ in window.persistSession() }
        .onChange(of: window.selectedTabID) { _, _ in
            window.inspectedFolderURL = nil
            toolbarSearchModel = nil
        }
        .onChange(of: window.isDualPaneEnabled) { _, enabled in
            if !enabled { secondaryToolbarSearchModel = nil }
        }
        .onChange(of: window.workspaceRevision) { _, _ in
            window.inspectedFolderURL = nil
            toolbarSearchModel = nil
            secondaryToolbarSearchModel = nil
        }
    }

    private var combinedStoreNotice: String? {
        let messages = [window.sessionRecoveryNotice, storeNotice]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return messages.isEmpty ? nil : messages.joined(separator: " ")
    }

    @ViewBuilder
    private func browserTopControls(for current: TabModel) -> some View {
        VStack(spacing: 0) {
            if window.showToolbar {
                TabBar(
                    toolbar: browserToolbar(for: current)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                HStack(spacing: 8) {
                    browserTabSwitcher
                        .frame(width: 210, height: 36, alignment: .leading)
                    processActivityHub
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                    .frame(height: 44)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .rbwmAnimate(window.showToolbar, using: RBWMMotion.panel)
    }

    private func browserMainArea(for current: TabModel) -> some View {
        GeometryReader { geometry in
            let sidebarWidth = window.showSidebar ? geometry.size.width * 0.2 : 0
            let inspectorRange = Metrics.inlineInspectorRange(
                containerWidth: geometry.size.width,
                sidebarWidth: sidebarWidth
            )
            let responsivePanelWidth = Binding(
                get: { panelWidth.clamped(to: inspectorRange) },
                set: { panelWidth = $0.clamped(to: inspectorRange) }
            )
            HStack(spacing: 0) {
                if window.showSidebar {
                    SidebarView(
                        current: current.location,
                        onSelect: { location in
                            current.navigate(to: location)
                        },
                        onDropIntoFavorite: { urls, folder, copy in
                            transfer(urls, into: folder, in: current, copy: copy)
                        }
                    )
                    .frame(width: sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
                browserPanes(for: current)
                    .frame(minWidth: Metrics.contentMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                if let panel = window.rightPanel {
                    ResizablePane(
                        width: responsivePanelWidth,
                        range: inspectorRange,
                        handleEdge: .leading
                    ) {
                        RightPanels(
                            panel: panel,
                            selectedItem: selectedItems(in: current).first,
                            folderURL: window.inspectedFolderURL ?? folderURL(of: current),
                            onClose: { window.rightPanel = nil }
                        )
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .rbwmAnimate(window.showSidebar, using: RBWMMotion.panel)
            .rbwmAnimate(window.rightPanel?.rawValue ?? "", using: RBWMMotion.panel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func browserPanes(for selected: TabModel) -> some View {
        if window.isDualPaneEnabled, let secondary = window.secondaryPane {
            HStack(spacing: 0) {
                browserPane(for: window.activeTab, side: .primary, isSecondary: false)
                Divider()
                browserPane(for: secondary, side: .secondary, isSecondary: true)
            }
        } else {
            browserContentArea(for: selected)
        }
    }

    private func browserPane(
        for tab: TabModel,
        side: BrowserPaneSide,
        isSecondary: Bool
    ) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(Color.textSecondary)
                Text(tab.location.displayName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    window.focusPane(side)
                } label: {
                    Label(side == .primary ? "Primary" : "Secondary", systemImage: "scope")
                }
                .buttonStyle(.bordered)
                .tint(window.activePaneSide == side ? Color.themeAccent : Color.secondary)
                .controlSize(.small)
                .accessibilityLabel("Focus \(side == .primary ? "primary" : "secondary") pane")
                if let otherPane = window.secondaryPane {
                    let sourcePane = side == .primary ? otherPane : window.activeTab
                    Menu {
                        Button("Copy Selected Here", systemImage: "doc.on.doc") {
                            copyItems(
                                selectedItems(in: sourcePane).map(\.url),
                                into: tab,
                                from: sourcePane
                            )
                        }
                        Button("Move Selected Here", systemImage: "arrowshape.turn.up.right") {
                            moveItems(
                                selectedItems(in: sourcePane).map(\.url),
                                into: tab,
                                from: sourcePane
                            )
                        }
                    } label: {
                        Label("Transfer", systemImage: "arrow.left.arrow.right")
                    }
                    .menuStyle(.borderlessButton)
                    .disabled(selectedItems(in: sourcePane).isEmpty || !isLocalFolder(tab))
                    .help("Copy or move the other pane's selection into this folder")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            browserContentArea(for: tab, isSecondary: isSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func browserContentArea(for tab: TabModel, isSecondary: Bool = false) -> some View {
        let searchBinding = isSecondary ? $secondaryToolbarSearchModel : $toolbarSearchModel
        return ContentArea(
            tab: tab,
            window: window,
            cardSize: window.cardSize,
            gitStatus: gitStatus,
            commentedNames: commentedItemNames,
            onOpen: { open($0, in: tab) },
            onRefresh: { Task { await load(tab, recordRecent: false) } },
            onSearch: { text, scope, naturalLanguage in
                handleToolbarSearch(
                    text,
                    scope: scope,
                    naturalLanguage: naturalLanguage,
                    in: tab,
                    isSecondary: isSecondary
                )
            },
            onAction: { handle($0, action: $1, in: tab) },
            onBackgroundAction: { handleBackgroundAction($0, in: $1, tab: tab) },
            onDrop: { urls, folder in
                let copy = NSApp.currentEvent?.modifierFlags.contains(.option) == true
                transfer(urls, into: folder, in: tab, copy: copy)
            },
            toolbarSearchModel: searchBinding
        )
        .padding(8)
        .background(
            Color.sidePanelBackground,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .padding(8)
    }

    private func browserToolbar(for tab: TabModel) -> BrowserToolbar {
        let isSecondary = window.isDualPaneEnabled && window.activePaneSide == .secondary
        return BrowserToolbar(
            tab: tab,
            window: window,
            onOpenSearchWindow: { naturalLanguage in
                openSearchForTab(tab, naturalLanguage: naturalLanguage, isSecondary: isSecondary)
            },
            onNewTab: addTab,
            tabSwitcher: browserTabSwitcher,
            processActivityHub: processActivityHub,
            optionsPanel: optionsPanel(for: tab, isSecondary: isSecondary),
            canGoBack: !tab.backStack.isEmpty,
            canGoForward: !tab.forwardStack.isEmpty,
            onBack: { tab.goBack() },
            onForward: { tab.goForward() },
            gitStatus: gitStatus
        )
    }

    private var processActivityHub: ProcessActivityHub {
        ProcessActivityHub(
            operationCenter: fileOperationCenter,
            onManageRecovery: {
                Task {
                    await loadDurableOperationRecovery(showPrompt: false)
                    isDurableRecoveryPresented = true
                }
            }
        )
    }

    private var browserTabSwitcher: BrowserTabSwitcher {
        BrowserTabSwitcher(
            window: window,
            onClose: closeTab,
            onReopen: { _ = window.restoreRecentlyClosed() },
            onNewTab: addTab,
            onDetach: detachTab
        )
    }

    private func optionsPanel(for tab: TabModel, isSecondary: Bool = false) -> OptionsPanel {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return OptionsPanel(
            isShowing: $window.showingOptionsPanel,
            window: window,
            tab: tab,
            onUp: { tab.goUp() },
            onHome: { tab.navigate(to: .folder(home)) },
            onRefresh: { Task { await load(tab, recordRecent: false) } },
            onNewFolder: { beginCreateFolder(in: folderURL(of: tab), tab: tab) },
            onOpenFolderInTerminal: { openFolderInTerminal(in: tab) },
            onOpenGit: {
                let presentation = GitWorkspacePresentation(
                    rawValue: UserDefaults.standard.string(forKey: "rbwm.git.presentation")
                        ?? GitWorkspacePresentation.inline.rawValue
                ) ?? .inline
                if presentation == .standalone {
                    openWindow(value: GitWorkspaceWindow(root: folderURL(of: tab) ?? home))
                } else {
                    window.rightPanel = window.rightPanel == .git ? nil : .git
                }
            },
            openSearch: {
                openSearchForTab(tab, naturalLanguage: false, isSecondary: isSecondary)
            }
        )
    }

    private func makeWindowCommandAvailability(for tab: TabModel) -> WindowCommandAvailability {
        let isBrowsingFolder: Bool
        if case .folder = tab.location { isBrowsingFolder = true } else { isBrowsingFolder = false }
        return WindowCommandAvailability(
            selectedItemCount: tab.selection.count,
            visibleItemCount: tab.items.count,
            isBrowsingFolder: isBrowsingFolder,
            isDualPaneEnabled: window.isDualPaneEnabled
        )
    }

    private func makeWindowActions(for tab: TabModel) -> WindowActions {
        let isSecondary = window.isDualPaneEnabled && window.activePaneSide == .secondary
        let home = FileManager.default.homeDirectoryForCurrentUser
        return WindowActions(
            newTab: addTab,
            closeTab: { closeTab(tab.id) },
            reopenTab: { _ = window.restoreRecentlyClosed() },
            selectNextTab: { window.selectAdjacentTab(by: 1) },
            selectPreviousTab: { window.selectAdjacentTab(by: -1) },
            newFolder: { beginCreateFolder(in: folderURL(of: tab), tab: tab) },
            refresh: { Task { await load(tab, recordRecent: false) } },
            goHome: { tab.navigate(to: .folder(home)) },
            goUp: { tab.goUp() },
            goRecents: { tab.navigate(to: .recents) },
            toggleSidebar: { window.showSidebar.toggle() },
            togglePathBar: { window.showPathBar.toggle() },
            setViewMode: { tab.viewMode = $0 },
            zoomIn: { window.cardSize = window.cardSize.larger },
            zoomOut: { window.cardSize = window.cardSize.smaller },
            toggleTerminal: { window.terminalOpen.toggle() },
            toggleQuickActions: { window.quickActionsOpen.toggle() },
            toggleInfo: {
                window.inspectedFolderURL = nil
                window.rightPanel = window.rightPanel == .info ? nil : .info
            },
            openFolder: presentOpenPanel,
            openSearchWindow: { naturalLanguage in
                openSearchForTab(tab, naturalLanguage: naturalLanguage, isSecondary: isSecondary)
            },
            perform: { performBrowserCommand($0, in: tab) }
        )
    }

    private func openSearchForTab(
        _ tab: TabModel,
        naturalLanguage: Bool,
        isSecondary: Bool = false
    ) {
        let root = folderURL(of: tab) ?? FileManager.default.homeDirectoryForCurrentUser
        let mode = SearchMode(rawValue: searchModeRaw) ?? .external
        guard mode == .inline else {
            openWindow(value: SearchWindow(root: root, naturalLanguage: naturalLanguage))
            return
        }

        let existing = isSecondary ? secondaryToolbarSearchModel : toolbarSearchModel
        let model = existing.flatMap { $0.root.standardizedFileURL == root.standardizedFileURL ? $0 : nil }
            ?? SearchModel(root: root)
        if naturalLanguage {
            model.scope = .global
        } else if model.query.isEmpty {
            model.scope = .currentFolder
        }
        model.naturalLanguage = naturalLanguage
        if isSecondary {
            secondaryToolbarSearchModel = model
        } else {
            toolbarSearchModel = model
        }
        NotificationCenter.default.post(name: .rbwmFocusInlineSearch, object: tab.id)
    }

    private func handleToolbarSearch(
        _ text: String,
        scope: SearchScope,
        naturalLanguage: Bool,
        in tab: TabModel,
        isSecondary: Bool = false
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingModel = isSecondary ? secondaryToolbarSearchModel : toolbarSearchModel
        var selectedRoot: URL?
        if !trimmed.isEmpty {
            let root = existingModel?.root
                ?? folderURL(of: tab)
                ?? FileManager.default.homeDirectoryForCurrentUser
            let model = existingModel ?? SearchModel(root: root, query: text)
            model.query = text
            model.scope = scope
            model.naturalLanguage = naturalLanguage
            if isSecondary {
                secondaryToolbarSearchModel = model
            } else {
                toolbarSearchModel = model
            }
            selectedRoot = model.root
        } else if isSecondary {
            secondaryToolbarSearchModel = nil
        } else {
            toolbarSearchModel = nil
        }
        performSearch(
            text,
            scope: scope,
            naturalLanguage: naturalLanguage,
            in: tab,
            searchRoot: selectedRoot
        )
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
            .onChange(of: window.secondaryPane?.snapshot) { _, _ in window.persistSession() }
            .onChange(of: window.activePaneSide) { _, _ in window.persistSession() }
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
        attachDurableRecoveryDialog(to: attachConflictReviewDialog(to: attachViewOptionsPopover(
            to: attachBatchRenameDialog(to: attachErrorDialog(
                to: attachTrashDialog(to: attachRenameDialog(to: attachCreateDialogs(to: view)))
            ))
        )))
    }

    private func attachDurableRecoveryDialog<V: View>(to view: V) -> some View {
        view.sheet(isPresented: $isDurableRecoveryPresented) {
            FileOperationRecoverySheet(
                jobs: durableRecoveryJobs,
                undoEntries: durableUndoEntries,
                onResume: resumeDurableCopyJob,
                onDismissJob: dismissDurableCopyJob,
                onRevealSource: revealDurableCopySource,
                onRevealDestination: revealDurableCopyDestination,
                onApplyUndo: applyPersistentUndoEntry,
                onDismissUndo: dismissDurableUndoEntry,
                onClose: closeDurableRecovery
            )
        }
    }

    private func attachConflictReviewDialog<V: View>(to view: V) -> some View {
        view.sheet(isPresented: $isConflictReviewPresented) {
            if let plan = conflictReviewPlan {
                FileConflictReviewSheet(
                    plan: plan,
                    allowsMerge: pendingConflictIsCopy,
                    onCancel: cancelConflictReview,
                    onApply: applyConflictReview
                )
            }
        }
    }

    private func attachViewOptionsPopover<V: View>(to view: V) -> some View {
        view.popover(isPresented: $window.showViewOptions) {
            ViewOptionsPopover(window: window, tab: selectedTab, isPresented: $window.showViewOptions)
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
