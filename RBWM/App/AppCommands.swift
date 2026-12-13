import SwiftUI

/// App-wide commands are delivered to the active window through NotificationCenter.
struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut(ShortcutRegistry.newWindow.keyEquivalent, modifiers: ShortcutRegistry.newWindow.eventModifiers)
            Button("Open…") { NotificationCenter.default.post(name: .rbwmOpenFolder, object: nil) }
                .keyboardShortcut(ShortcutRegistry.open.keyEquivalent, modifiers: ShortcutRegistry.open.eventModifiers)
            Divider()
            Button("New Tab") { NotificationCenter.default.post(name: .rbwmNewTab, object: nil) }
                .keyboardShortcut(ShortcutRegistry.newTab.keyEquivalent, modifiers: ShortcutRegistry.newTab.eventModifiers)
            Button("New Folder…") { NotificationCenter.default.post(name: .rbwmNewFolder, object: nil) }
                .keyboardShortcut(ShortcutRegistry.newFolder.keyEquivalent, modifiers: ShortcutRegistry.newFolder.eventModifiers)
            Divider()
            Button("Close Tab") { NotificationCenter.default.post(name: .rbwmCloseTab, object: nil) }
                .keyboardShortcut(ShortcutRegistry.closeTab.keyEquivalent, modifiers: ShortcutRegistry.closeTab.eventModifiers)
            Button("Reopen Closed Tab") { NotificationCenter.default.post(name: .rbwmReopenTab, object: nil) }
                .keyboardShortcut(ShortcutRegistry.reopenTab.keyEquivalent, modifiers: ShortcutRegistry.reopenTab.eventModifiers)
        }

        CommandGroup(after: .undoRedo) {
            Button("Refresh") { NotificationCenter.default.post(name: .rbwmRefresh, object: nil) }
                .keyboardShortcut(ShortcutRegistry.refresh.keyEquivalent, modifiers: ShortcutRegistry.refresh.eventModifiers)
        }

        CommandMenu("Go") {
            Button("Home") { NotificationCenter.default.post(name: .rbwmGoHome, object: nil) }
                .keyboardShortcut(ShortcutRegistry.home.keyEquivalent, modifiers: ShortcutRegistry.home.eventModifiers)
            Button("Enclosing Folder") { NotificationCenter.default.post(name: .rbwmGoUp, object: nil) }
                .keyboardShortcut(ShortcutRegistry.enclosingFolder.keyEquivalent, modifiers: ShortcutRegistry.enclosingFolder.eventModifiers)
            Button("Recents") { NotificationCenter.default.post(name: .rbwmGoRecents, object: nil) }
        }

        CommandMenu("View") {
            Button("Zoom In") { NotificationCenter.default.post(name: .rbwmZoomIn, object: nil) }
                .keyboardShortcut(ShortcutRegistry.zoomIn.keyEquivalent, modifiers: ShortcutRegistry.zoomIn.eventModifiers)
            Button("Zoom Out") { NotificationCenter.default.post(name: .rbwmZoomOut, object: nil) }
                .keyboardShortcut(ShortcutRegistry.zoomOut.keyEquivalent, modifiers: ShortcutRegistry.zoomOut.eventModifiers)
            Divider()
            Button("Toggle Sidebar") { NotificationCenter.default.post(name: .rbwmToggleSidebar, object: nil) }
                .keyboardShortcut(ShortcutRegistry.toggleSidebar.keyEquivalent, modifiers: ShortcutRegistry.toggleSidebar.eventModifiers)
            Button("Toggle Path Bar") { NotificationCenter.default.post(name: .rbwmTogglePathBar, object: nil) }
            Divider()
            Button("Grid") { NotificationCenter.default.post(name: .rbwmSetViewMode, object: ViewMode.grid) }
                .keyboardShortcut(ShortcutRegistry.grid.keyEquivalent, modifiers: ShortcutRegistry.grid.eventModifiers)
            Button("List") { NotificationCenter.default.post(name: .rbwmSetViewMode, object: ViewMode.list) }
                .keyboardShortcut(ShortcutRegistry.list.keyEquivalent, modifiers: ShortcutRegistry.list.eventModifiers)
            Button("Columns") { NotificationCenter.default.post(name: .rbwmSetViewMode, object: ViewMode.columns) }
                .keyboardShortcut(ShortcutRegistry.columns.keyEquivalent, modifiers: ShortcutRegistry.columns.eventModifiers)
            Button("Gallery") { NotificationCenter.default.post(name: .rbwmSetViewMode, object: ViewMode.gallery) }
                .keyboardShortcut(ShortcutRegistry.gallery.keyEquivalent, modifiers: ShortcutRegistry.gallery.eventModifiers)
        }

        CommandMenu("Tools") {
            if FeatureFlags.terminalEnabled {
                Button("Toggle Terminal") { NotificationCenter.default.post(name: .rbwmToggleTerminal, object: nil) }
                    .keyboardShortcut(ShortcutRegistry.terminal.keyEquivalent, modifiers: ShortcutRegistry.terminal.eventModifiers)
            }
            Button("Quick Actions") { NotificationCenter.default.post(name: .rbwmToggleQuickActions, object: nil) }
                .keyboardShortcut(ShortcutRegistry.quickActions.keyEquivalent, modifiers: ShortcutRegistry.quickActions.eventModifiers)
            Button("Search") { NotificationCenter.default.post(name: .rbwmFocusSearch, object: nil) }
                .keyboardShortcut(ShortcutRegistry.search.keyEquivalent, modifiers: ShortcutRegistry.search.eventModifiers)
            Button("Natural-Language Search") { NotificationCenter.default.post(name: .rbwmFocusNaturalSearch, object: nil) }
                .keyboardShortcut(ShortcutRegistry.naturalSearch.keyEquivalent, modifiers: ShortcutRegistry.naturalSearch.eventModifiers)
            Button("Get Info") { NotificationCenter.default.post(name: .rbwmToggleInfo, object: nil) }
                .keyboardShortcut(ShortcutRegistry.getInfo.keyEquivalent, modifiers: ShortcutRegistry.getInfo.eventModifiers)
        }
    }
}

extension Notification.Name {
    static let rbwmNewTab = Notification.Name("rbwm.command.newTab")
    static let rbwmCloseTab = Notification.Name("rbwm.command.closeTab")
    static let rbwmReopenTab = Notification.Name("rbwm.command.reopenTab")
    static let rbwmNewFolder = Notification.Name("rbwm.command.newFolder")
    static let rbwmRefresh = Notification.Name("rbwm.command.refresh")
    static let rbwmGoHome = Notification.Name("rbwm.command.goHome")
    static let rbwmGoUp = Notification.Name("rbwm.command.goUp")
    static let rbwmGoRecents = Notification.Name("rbwm.command.goRecents")
    static let rbwmToggleSidebar = Notification.Name("rbwm.command.toggleSidebar")
    static let rbwmTogglePathBar = Notification.Name("rbwm.command.togglePathBar")
    static let rbwmSetViewMode = Notification.Name("rbwm.command.setViewMode")
    static let rbwmToggleTerminal = Notification.Name("rbwm.command.toggleTerminal")
    static let rbwmToggleQuickActions = Notification.Name("rbwm.command.toggleQuickActions")
    static let rbwmFocusSearch = Notification.Name("rbwm.command.focusSearch")
    static let rbwmFocusNaturalSearch = Notification.Name("rbwm.command.focusNaturalSearch")
    static let rbwmToggleInfo = Notification.Name("rbwm.command.toggleInfo")
    static let rbwmOpenURLs = Notification.Name("rbwm.command.openURLs")
    static let rbwmOpenFolder = Notification.Name("rbwm.command.openFolder")
    static let rbwmCommentsChanged = Notification.Name("rbwm.comments.changed")
    static let rbwmFolderContentsChanged = Notification.Name("rbwm.folderContents.changed")
    static let rbwmZoomIn = Notification.Name("rbwm.command.zoomIn")
    static let rbwmZoomOut = Notification.Name("rbwm.command.zoomOut")
    static let rbwmUndoFailed = Notification.Name("rbwm.undo.failed")
}
