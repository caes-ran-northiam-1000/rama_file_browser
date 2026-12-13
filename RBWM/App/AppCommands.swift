import SwiftUI

/// App-wide commands. Commands that act on the focused window use FocusedValues instead of NotificationCenter.
struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.searchRootURL) private var searchRootURL
    @FocusedValue(\.windowActions) private var windowActions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut(ShortcutRegistry.newWindow.keyEquivalent, modifiers: ShortcutRegistry.newWindow.eventModifiers)
            Button("Open…") { windowActions?.openFolder() }
                .keyboardShortcut(ShortcutRegistry.open.keyEquivalent, modifiers: ShortcutRegistry.open.eventModifiers)
                .disabled(windowActions == nil)
            Divider()
            Button("New Tab") { windowActions?.newTab() }
                .keyboardShortcut(ShortcutRegistry.newTab.keyEquivalent, modifiers: ShortcutRegistry.newTab.eventModifiers)
                .disabled(windowActions == nil)
            Button("New Folder…") { windowActions?.newFolder() }
                .keyboardShortcut(ShortcutRegistry.newFolder.keyEquivalent, modifiers: ShortcutRegistry.newFolder.eventModifiers)
                .disabled(windowActions == nil)
            Divider()
            Button("Close Tab") { windowActions?.closeTab() }
                .keyboardShortcut(ShortcutRegistry.closeTab.keyEquivalent, modifiers: ShortcutRegistry.closeTab.eventModifiers)
                .disabled(windowActions == nil)
            Button("Reopen Closed Tab") { windowActions?.reopenTab() }
                .keyboardShortcut(ShortcutRegistry.reopenTab.keyEquivalent, modifiers: ShortcutRegistry.reopenTab.eventModifiers)
                .disabled(windowActions == nil)
        }

        CommandGroup(after: .undoRedo) {
            Button("Refresh") { windowActions?.refresh() }
                .keyboardShortcut(ShortcutRegistry.refresh.keyEquivalent, modifiers: ShortcutRegistry.refresh.eventModifiers)
                .disabled(windowActions == nil)
        }

        CommandMenu("Go") {
            Button("Home") { windowActions?.goHome() }
                .keyboardShortcut(ShortcutRegistry.home.keyEquivalent, modifiers: ShortcutRegistry.home.eventModifiers)
                .disabled(windowActions == nil)
            Button("Enclosing Folder") { windowActions?.goUp() }
                .keyboardShortcut(ShortcutRegistry.enclosingFolder.keyEquivalent, modifiers: ShortcutRegistry.enclosingFolder.eventModifiers)
                .disabled(windowActions == nil)
            Button("Recents") { windowActions?.goRecents() }
                .disabled(windowActions == nil)
        }

        CommandMenu("View") {
            Button("Zoom In") { windowActions?.zoomIn() }
                .keyboardShortcut(ShortcutRegistry.zoomIn.keyEquivalent, modifiers: ShortcutRegistry.zoomIn.eventModifiers)
                .disabled(windowActions == nil)
            Button("Zoom Out") { windowActions?.zoomOut() }
                .keyboardShortcut(ShortcutRegistry.zoomOut.keyEquivalent, modifiers: ShortcutRegistry.zoomOut.eventModifiers)
                .disabled(windowActions == nil)
            Divider()
            Button("Toggle Sidebar") { windowActions?.toggleSidebar() }
                .keyboardShortcut(ShortcutRegistry.toggleSidebar.keyEquivalent, modifiers: ShortcutRegistry.toggleSidebar.eventModifiers)
                .disabled(windowActions == nil)
            Button("Toggle Path Bar") { windowActions?.togglePathBar() }
                .disabled(windowActions == nil)
            Divider()
            Button("Grid") { windowActions?.setViewMode(.grid) }
                .keyboardShortcut(ShortcutRegistry.grid.keyEquivalent, modifiers: ShortcutRegistry.grid.eventModifiers)
                .disabled(windowActions == nil)
            Button("List") { windowActions?.setViewMode(.list) }
                .keyboardShortcut(ShortcutRegistry.list.keyEquivalent, modifiers: ShortcutRegistry.list.eventModifiers)
                .disabled(windowActions == nil)
            Button("Columns") { windowActions?.setViewMode(.columns) }
                .keyboardShortcut(ShortcutRegistry.columns.keyEquivalent, modifiers: ShortcutRegistry.columns.eventModifiers)
                .disabled(windowActions == nil)
        }

        CommandMenu("Tools") {
            if FeatureFlags.terminalEnabled {
                Button("Toggle Terminal") { windowActions?.toggleTerminal() }
                    .keyboardShortcut(ShortcutRegistry.terminal.keyEquivalent, modifiers: ShortcutRegistry.terminal.eventModifiers)
                    .disabled(windowActions == nil)
            }
            Button("Quick Actions") { windowActions?.toggleQuickActions() }
                .keyboardShortcut(ShortcutRegistry.quickActions.keyEquivalent, modifiers: ShortcutRegistry.quickActions.eventModifiers)
                .disabled(windowActions == nil)
            Button("Search in New Window") {
                openWindow(value: SearchWindow(root: searchRootURL ?? FileManager.default.homeDirectoryForCurrentUser))
            }
                .keyboardShortcut(ShortcutRegistry.searchWindow.keyEquivalent, modifiers: ShortcutRegistry.searchWindow.eventModifiers)
            Button("Search") { NotificationCenter.default.post(name: .rbwmFocusSearch, object: nil) }
                .keyboardShortcut(ShortcutRegistry.search.keyEquivalent, modifiers: ShortcutRegistry.search.eventModifiers)
            Button("Natural-Language Search") { NotificationCenter.default.post(name: .rbwmFocusNaturalSearch, object: nil) }
                .keyboardShortcut(ShortcutRegistry.naturalSearch.keyEquivalent, modifiers: ShortcutRegistry.naturalSearch.eventModifiers)
            Button("Get Info") { windowActions?.toggleInfo() }
                .keyboardShortcut(ShortcutRegistry.getInfo.keyEquivalent, modifiers: ShortcutRegistry.getInfo.eventModifiers)
                .disabled(windowActions == nil)
        }
    }
}

extension Notification.Name {
    // Cross-window notifications (must stay)
    static let rbwmCommentsChanged = Notification.Name("rbwm.comments.changed")
    static let rbwmFolderContentsChanged = Notification.Name("rbwm.folderContents.changed")
    static let rbwmUndoFailed = Notification.Name("rbwm.undo.failed")
    static let rbwmOpenURLs = Notification.Name("rbwm.command.openURLs")
    
    // View-specific notifications (used by BrowserToolbar and other views)
    static let rbwmFocusSearch = Notification.Name("rbwm.command.focusSearch")
    static let rbwmFocusNaturalSearch = Notification.Name("rbwm.command.focusNaturalSearch")
    static let rbwmFindDuplicates = Notification.Name("rbwm.command.findDuplicates")
}
