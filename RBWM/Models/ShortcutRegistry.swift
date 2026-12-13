import SwiftUI

/// Central source of truth for the app's menu shortcuts (brief §10.1–10.2).
struct AppShortcut: Hashable, Sendable {
    enum Modifier: String, Hashable, Sendable {
        case command
        case shift
        case option
    }

    let action: String
    let key: String
    let modifiers: Set<Modifier>

    var combination: String {
        modifiers.map(\.rawValue).sorted().joined(separator: "+") + "+" + key.lowercased()
    }

    var keyEquivalent: KeyEquivalent {
        KeyEquivalent(Character(key))
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        return result
    }
}

enum ShortcutRegistry {
    static let newWindow = AppShortcut(action: "New Window", key: "n", modifiers: [.command])
    static let open = AppShortcut(action: "Open", key: "o", modifiers: [.command])
    static let newTab = AppShortcut(action: "New Tab", key: "t", modifiers: [.command])
    static let newFolder = AppShortcut(action: "New Folder", key: "n", modifiers: [.command, .shift])
    static let closeTab = AppShortcut(action: "Close Tab", key: "w", modifiers: [.command])
    static let reopenTab = AppShortcut(action: "Reopen Closed Tab", key: "t", modifiers: [.command, .shift])
    static let refresh = AppShortcut(action: "Refresh", key: "r", modifiers: [.command])
    static let home = AppShortcut(action: "Home", key: "h", modifiers: [.command, .shift])
    static let enclosingFolder = AppShortcut(action: "Enclosing Folder", key: "\\", modifiers: [.command])
    static let toggleSidebar = AppShortcut(action: "Toggle Sidebar", key: "s", modifiers: [.command, .option])
    static let grid = AppShortcut(action: "Grid", key: "1", modifiers: [.command])
    static let list = AppShortcut(action: "List", key: "2", modifiers: [.command])
    static let columns = AppShortcut(action: "Columns", key: "3", modifiers: [.command])
    static let terminal = AppShortcut(action: "Toggle Terminal", key: "`", modifiers: [.command])
    static let quickActions = AppShortcut(action: "Quick Actions", key: "a", modifiers: [.command, .shift])
    static let search = AppShortcut(action: "Search", key: "f", modifiers: [.command])
    static let naturalSearch = AppShortcut(action: "Natural-Language Search", key: "f", modifiers: [.command, .shift])
    static let searchWindow = AppShortcut(action: "Search in New Window", key: "f", modifiers: [.command, .option])
    static let getInfo = AppShortcut(action: "Get Info", key: "i", modifiers: [.command])
    static let zoomIn = AppShortcut(action: "Zoom In", key: "+", modifiers: [.command])
    static let zoomOut = AppShortcut(action: "Zoom Out", key: "-", modifiers: [.command])

    static let all: [AppShortcut] = [
        newWindow, open, newTab, newFolder, closeTab, reopenTab, refresh, home,
        enclosingFolder, toggleSidebar, grid, list, columns, terminal,
        quickActions, search, naturalSearch, searchWindow, getInfo, zoomIn, zoomOut
    ]
}
