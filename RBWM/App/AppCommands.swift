import AppKit
import SwiftUI

/// App-wide commands. Commands that act on the focused window use FocusedValues instead of NotificationCenter.
struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.searchRootURL) private var searchRootURL
    @FocusedValue(\.windowActions) private var windowActions
    @FocusedValue(\.isTextInputFocused) private var isTextInputFocused: Bool?
    @FocusedValue(\.windowCommandAvailability) private var availability
    @FocusedValue(\.openQuickOpen) private var openQuickOpen: QuickOpenAction?
    @FocusedValue(\.showOperationRecovery) private var showOperationRecovery: OperationRecoveryAction?

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut(ShortcutRegistry.newWindow.keyEquivalent, modifiers: ShortcutRegistry.newWindow.eventModifiers)
            Button("Open Folder…") { windowActions?.openFolder() }
                .keyboardShortcut(ShortcutRegistry.open.keyEquivalent, modifiers: ShortcutRegistry.open.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Open Selected") { windowActions?.perform(.openSelected) }
                .keyboardShortcut(ShortcutRegistry.openSelected.keyEquivalent, modifiers: ShortcutRegistry.openSelected.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
            Divider()
            Button("New Tab") { windowActions?.newTab() }
                .keyboardShortcut(ShortcutRegistry.newTab.keyEquivalent, modifiers: ShortcutRegistry.newTab.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("New Folder…") { windowActions?.newFolder() }
                .keyboardShortcut(ShortcutRegistry.newFolder.keyEquivalent, modifiers: ShortcutRegistry.newFolder.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.isBrowsingFolder != true)
            Button("New Folder with Selection…") { windowActions?.perform(.newFolderWithSelection) }
                .keyboardShortcut(
                    ShortcutRegistry.newFolderWithSelection.keyEquivalent,
                    modifiers: ShortcutRegistry.newFolderWithSelection.eventModifiers
                )
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.canCreateFolderWithSelection != true)
            Divider()
            Button("Close Window or Tab") { windowActions?.closeTab() }
                .keyboardShortcut(ShortcutRegistry.closeTab.keyEquivalent, modifiers: ShortcutRegistry.closeTab.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Close All Windows") {
                NSApp.windows.filter(\.isVisible).forEach { $0.performClose(nil) }
            }
            .keyboardShortcut(ShortcutRegistry.closeAllWindows.keyEquivalent, modifiers: ShortcutRegistry.closeAllWindows.eventModifiers)
            Button("Reopen Closed Tab") { windowActions?.reopenTab() }
                .keyboardShortcut(ShortcutRegistry.reopenTab.keyEquivalent, modifiers: ShortcutRegistry.reopenTab.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Divider()
            Button("Copy") { windowActions?.perform(.copy) }
                .keyboardShortcut(ShortcutRegistry.copy.keyEquivalent, modifiers: ShortcutRegistry.copy.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
            Button("Cut") { windowActions?.perform(.cut) }
                .keyboardShortcut(ShortcutRegistry.cut.keyEquivalent, modifiers: ShortcutRegistry.cut.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
            Button("Paste") { windowActions?.perform(.paste) }
                .keyboardShortcut(ShortcutRegistry.paste.keyEquivalent, modifiers: ShortcutRegistry.paste.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.canPasteIntoLocation != true)
            Button("Move Clipboard Items Here") { windowActions?.perform(.movePaste) }
                .keyboardShortcut(ShortcutRegistry.moveClipboard.keyEquivalent, modifiers: ShortcutRegistry.moveClipboard.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.canPasteIntoLocation != true)
            Button("Duplicate") { windowActions?.perform(.duplicate) }
                .keyboardShortcut(ShortcutRegistry.duplicate.keyEquivalent, modifiers: ShortcutRegistry.duplicate.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
            Button("Move to Bin") { windowActions?.perform(.moveToBin) }
                .keyboardShortcut(ShortcutRegistry.moveToBin.keyEquivalent, modifiers: ShortcutRegistry.moveToBin.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
            Button("Empty Trash…") { windowActions?.perform(.emptyTrash) }
                .keyboardShortcut(ShortcutRegistry.emptyTrash.keyEquivalent, modifiers: ShortcutRegistry.emptyTrash.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Show Original") { windowActions?.perform(.showOriginal) }
                .keyboardShortcut(ShortcutRegistry.showOriginal.keyEquivalent, modifiers: ShortcutRegistry.showOriginal.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSingleSelection != true)
            Button("Rename") { windowActions?.perform(.rename) }
                .keyboardShortcut(ShortcutRegistry.rename.keyEquivalent, modifiers: ShortcutRegistry.rename.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSingleSelection != true)
            Button("Select All") { windowActions?.perform(.selectAll) }
                .keyboardShortcut(ShortcutRegistry.selectAll.keyEquivalent, modifiers: ShortcutRegistry.selectAll.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.canSelectAll != true)
        }

        CommandGroup(replacing: .appSettings) {
            SettingsLink()
                .keyboardShortcut(ShortcutRegistry.settings.keyEquivalent, modifiers: ShortcutRegistry.settings.eventModifiers)
        }

        // Keep SwiftUI's native Undo/Redo commands. FileUndoCoordinator registers each
        // reversible browser operation with the focused window's environment UndoManager.
        CommandGroup(after: .undoRedo) {
            Button("Refresh") { windowActions?.refresh() }
                .disabled(windowActions == nil || isTextInputFocused == true)
        }

        CommandMenu("Go") {
            Button("Previous Tab") { windowActions?.selectPreviousTab() }
                .keyboardShortcut(ShortcutRegistry.previousTab.keyEquivalent, modifiers: ShortcutRegistry.previousTab.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Next Tab") { windowActions?.selectNextTab() }
                .keyboardShortcut(ShortcutRegistry.nextTab.keyEquivalent, modifiers: ShortcutRegistry.nextTab.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Divider()
            Button("Home") { windowActions?.goHome() }
                .keyboardShortcut(ShortcutRegistry.home.keyEquivalent, modifiers: ShortcutRegistry.home.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Enclosing Folder") { windowActions?.goUp() }
                .keyboardShortcut(ShortcutRegistry.enclosingFolder.keyEquivalent, modifiers: ShortcutRegistry.enclosingFolder.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Back") { windowActions?.perform(.back) }
                .keyboardShortcut(ShortcutRegistry.goBack.keyEquivalent, modifiers: ShortcutRegistry.goBack.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Forward") { windowActions?.perform(.forward) }
                .keyboardShortcut(ShortcutRegistry.goForward.keyEquivalent, modifiers: ShortcutRegistry.goForward.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Go to Folder…") { windowActions?.perform(.focusGoToFolder) }
                .keyboardShortcut(ShortcutRegistry.goToFolder.keyEquivalent, modifiers: ShortcutRegistry.goToFolder.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Quick Open in Project") { openQuickOpen?.perform() }
                .keyboardShortcut(
                    ShortcutRegistry.quickOpen.keyEquivalent,
                    modifiers: ShortcutRegistry.quickOpen.eventModifiers
                )
                .disabled(openQuickOpen == nil || isTextInputFocused == true)
            Button("Connect to Server…") { windowActions?.perform(.connectToServer) }
                .keyboardShortcut(ShortcutRegistry.connectServer.keyEquivalent, modifiers: ShortcutRegistry.connectServer.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Divider()
            Button("Recents") { windowActions?.goRecents() }
                .keyboardShortcut(ShortcutRegistry.recents.keyEquivalent, modifiers: ShortcutRegistry.recents.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Desktop") { windowActions?.perform(.navigate(.folder(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")))) }
                .keyboardShortcut(ShortcutRegistry.desktop.keyEquivalent, modifiers: ShortcutRegistry.desktop.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Downloads") { windowActions?.perform(.navigate(.folder(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")))) }
                .keyboardShortcut(ShortcutRegistry.downloads.keyEquivalent, modifiers: ShortcutRegistry.downloads.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Documents") { windowActions?.perform(.navigate(.folder(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")))) }
                .keyboardShortcut(ShortcutRegistry.documents.keyEquivalent, modifiers: ShortcutRegistry.documents.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Applications") { windowActions?.perform(.navigate(.folder(URL(fileURLWithPath: "/Applications")))) }
                .keyboardShortcut(ShortcutRegistry.applications.keyEquivalent, modifiers: ShortcutRegistry.applications.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Utilities") { windowActions?.perform(.navigate(.folder(URL(fileURLWithPath: "/Applications/Utilities")))) }
                .keyboardShortcut(ShortcutRegistry.utilities.keyEquivalent, modifiers: ShortcutRegistry.utilities.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("iCloud Drive") {
                windowActions?.perform(.navigate(.folder(
                    FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
                )))
            }
                .keyboardShortcut(ShortcutRegistry.iCloudDrive.keyEquivalent, modifiers: ShortcutRegistry.iCloudDrive.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Computer") { windowActions?.perform(.navigate(.folder(URL(fileURLWithPath: "/")))) }
                .keyboardShortcut(ShortcutRegistry.computer.keyEquivalent, modifiers: ShortcutRegistry.computer.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Network") { windowActions?.perform(.navigate(.folder(URL(fileURLWithPath: "/Network")))) }
                .keyboardShortcut(ShortcutRegistry.network.keyEquivalent, modifiers: ShortcutRegistry.network.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
        }

        CommandMenu("View") {
            Button("Zoom In") { windowActions?.zoomIn() }
                .keyboardShortcut(ShortcutRegistry.zoomIn.keyEquivalent, modifiers: ShortcutRegistry.zoomIn.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Zoom Out") { windowActions?.zoomOut() }
                .keyboardShortcut(ShortcutRegistry.zoomOut.keyEquivalent, modifiers: ShortcutRegistry.zoomOut.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Divider()
            Button("Toggle Sidebar") { windowActions?.toggleSidebar() }
                .keyboardShortcut(ShortcutRegistry.toggleSidebar.keyEquivalent, modifiers: ShortcutRegistry.toggleSidebar.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Toggle Path Bar") { windowActions?.togglePathBar() }
                .keyboardShortcut(ShortcutRegistry.togglePathBar.keyEquivalent, modifiers: ShortcutRegistry.togglePathBar.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Toggle Toolbar") { windowActions?.perform(.toggleToolbar) }
                .keyboardShortcut(ShortcutRegistry.toggleToolbar.keyEquivalent, modifiers: ShortcutRegistry.toggleToolbar.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Toggle Hidden Files") { windowActions?.perform(.toggleHidden) }
                .keyboardShortcut(ShortcutRegistry.toggleHidden.keyEquivalent, modifiers: ShortcutRegistry.toggleHidden.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("View Options…") { windowActions?.perform(.viewOptions) }
                .keyboardShortcut(ShortcutRegistry.viewOptions.keyEquivalent, modifiers: ShortcutRegistry.viewOptions.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Divider()
            Button("Toggle Dual Pane") { windowActions?.perform(.toggleDualPane) }
                .keyboardShortcut(ShortcutRegistry.toggleDualPane.keyEquivalent, modifiers: ShortcutRegistry.toggleDualPane.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Focus Primary Pane") { windowActions?.perform(.focusPrimaryPane) }
                .keyboardShortcut(ShortcutRegistry.focusPrimaryPane.keyEquivalent, modifiers: ShortcutRegistry.focusPrimaryPane.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Focus Secondary Pane") { windowActions?.perform(.focusSecondaryPane) }
                .keyboardShortcut(ShortcutRegistry.focusSecondaryPane.keyEquivalent, modifiers: ShortcutRegistry.focusSecondaryPane.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.isDualPaneEnabled != true)
            Divider()
            Button("Grid") { windowActions?.setViewMode(.grid) }
                .keyboardShortcut(ShortcutRegistry.grid.keyEquivalent, modifiers: ShortcutRegistry.grid.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("List") { windowActions?.setViewMode(.list) }
                .keyboardShortcut(ShortcutRegistry.list.keyEquivalent, modifiers: ShortcutRegistry.list.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Columns") { windowActions?.setViewMode(.columns) }
                .keyboardShortcut(ShortcutRegistry.columns.keyEquivalent, modifiers: ShortcutRegistry.columns.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Gallery") { windowActions?.setViewMode(.gallery) }
                .keyboardShortcut(ShortcutRegistry.gallery.keyEquivalent, modifiers: ShortcutRegistry.gallery.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
        }

        CommandMenu("Tools") {
            if FeatureFlags.terminalEnabled {
                Button("Toggle Terminal") { windowActions?.toggleTerminal() }
                    .keyboardShortcut(ShortcutRegistry.terminal.keyEquivalent, modifiers: ShortcutRegistry.terminal.eventModifiers)
                    .disabled(windowActions == nil || isTextInputFocused == true)
            }
            Button("Quick Actions") { windowActions?.toggleQuickActions() }
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Search in New Window") {
                openWindow(value: SearchWindow(
                    root: searchRootURL ?? FileManager.default.homeDirectoryForCurrentUser,
                    scope: .recursive
                ))
            }
                .keyboardShortcut(ShortcutRegistry.searchWindow.keyEquivalent, modifiers: ShortcutRegistry.searchWindow.eventModifiers)
                .disabled(isTextInputFocused == true)
            Button("Search") { windowActions?.openSearchWindow(false) }
                .keyboardShortcut(ShortcutRegistry.search.keyEquivalent, modifiers: ShortcutRegistry.search.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Natural-Language Search") { windowActions?.openSearchWindow(true) }
                .disabled(windowActions == nil || isTextInputFocused == true)
            Button("Get Info") { windowActions?.toggleInfo() }
                .keyboardShortcut(ShortcutRegistry.getInfo.keyEquivalent, modifiers: ShortcutRegistry.getInfo.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true)
            Divider()
            Button("Operation Recovery…") { showOperationRecovery?.perform() }
                .disabled(showOperationRecovery == nil || isTextInputFocused == true)
            Button("Quick Look") { windowActions?.perform(.quickLook) }
                .keyboardShortcut(ShortcutRegistry.quickLook.keyEquivalent, modifiers: ShortcutRegistry.quickLook.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
            Button("Print…") { windowActions?.perform(.print) }
                .keyboardShortcut(ShortcutRegistry.print.keyEquivalent, modifiers: ShortcutRegistry.print.eventModifiers)
                .disabled(windowActions == nil || isTextInputFocused == true || availability?.hasSelection != true)
        }
    }
}

extension Notification.Name {
    // Cross-window notifications (must stay)
    static let rbwmCommentsChanged = Notification.Name("rbwm.comments.changed")
    static let rbwmFolderContentsChanged = Notification.Name("rbwm.folderContents.changed")
    static let rbwmUndoFailed = Notification.Name("rbwm.undo.failed")
    static let rbwmUndoCompleted = Notification.Name("rbwm.undo.completed")
    static let rbwmOpenURLs = Notification.Name("rbwm.command.openURLs")
    
    // View-specific notifications (used by BrowserToolbar and other views)
    static let rbwmFocusSearch = Notification.Name("rbwm.command.focusSearch")
    static let rbwmFocusInlineSearch = Notification.Name("rbwm.command.focusInlineSearch")
    static let rbwmFocusNaturalSearch = Notification.Name("rbwm.command.focusNaturalSearch")
    static let rbwmFocusGoToFolder = Notification.Name("rbwm.command.focusGoToFolder")
    static let rbwmQuickLookSelected = Notification.Name("rbwm.command.quickLookSelected")
}
