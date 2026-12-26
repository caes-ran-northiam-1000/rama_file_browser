import SwiftUI

/// Central source of truth for the app's menu shortcuts (brief §10.1–10.2).
struct AppShortcut: Hashable, Sendable {
    enum Modifier: String, Hashable, Sendable {
        case command
        case shift
        case option
        case control
    }

    let action: String
    let key: String
    let modifiers: Set<Modifier>

    var combination: String {
        modifiers.map(\.rawValue).sorted().joined(separator: "+") + "+" + key.lowercased()
    }

    var keyEquivalent: KeyEquivalent {
        switch key {
        case "space": .space
        case "return": .return
        case "delete": .delete
        case "up": .upArrow
        case "down": .downArrow
        case "left": .leftArrow
        case "right": .rightArrow
        case "tab": .tab
        default: KeyEquivalent(Character(key))
        }
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }
}

enum ShortcutRegistry {
    static let newWindow = AppShortcut(action: "New Window", key: "n", modifiers: [.command])
    static let open = AppShortcut(action: "Open", key: "o", modifiers: [.command])
    static let newTab = AppShortcut(action: "New Tab", key: "t", modifiers: [.command])
    static let nextTab = AppShortcut(action: "Next Tab", key: "tab", modifiers: [.control])
    static let previousTab = AppShortcut(action: "Previous Tab", key: "tab", modifiers: [.control, .shift])
    static let newFolder = AppShortcut(action: "New Folder", key: "n", modifiers: [.command, .shift])
    static let newFolderWithSelection = AppShortcut(action: "New Folder with Selection", key: "n", modifiers: [.command, .control])
    static let closeTab = AppShortcut(action: "Close Tab", key: "w", modifiers: [.command])
    static let closeAllWindows = AppShortcut(action: "Close All Windows", key: "w", modifiers: [.command, .option])
    static let showOriginal = AppShortcut(action: "Show Original", key: "r", modifiers: [.command])
    static let home = AppShortcut(action: "Home", key: "h", modifiers: [.command, .shift])
    static let enclosingFolder = AppShortcut(action: "Enclosing Folder", key: "up", modifiers: [.command])
    static let openSelected = AppShortcut(action: "Open Selected", key: "down", modifiers: [.command])
    static let goBack = AppShortcut(action: "Back", key: "[", modifiers: [.command])
    static let goForward = AppShortcut(action: "Forward", key: "]", modifiers: [.command])
    static let goToFolder = AppShortcut(action: "Go to Folder", key: "g", modifiers: [.command, .shift])
    static let connectServer = AppShortcut(action: "Connect to Server", key: "k", modifiers: [.command])
    static let toggleSidebar = AppShortcut(action: "Toggle Sidebar", key: "s", modifiers: [.command, .option])
    static let togglePathBar = AppShortcut(action: "Toggle Path Bar", key: "p", modifiers: [.command, .option])
    static let toggleToolbar = AppShortcut(action: "Toggle Toolbar", key: "t", modifiers: [.command, .option])
    static let viewOptions = AppShortcut(action: "View Options", key: "j", modifiers: [.command])
    static let grid = AppShortcut(action: "Grid", key: "1", modifiers: [.command])
    static let list = AppShortcut(action: "List", key: "2", modifiers: [.command])
    static let columns = AppShortcut(action: "Columns", key: "3", modifiers: [.command])
    static let gallery = AppShortcut(action: "Gallery", key: "4", modifiers: [.command])
    static let terminal = AppShortcut(action: "Toggle Terminal", key: "`", modifiers: [.command])
    static let search = AppShortcut(action: "Search", key: "f", modifiers: [.command])
    static let searchWindow = AppShortcut(action: "Search in New Window", key: "f", modifiers: [.command, .option])
    static let quickOpen = AppShortcut(action: "Quick Open", key: "p", modifiers: [.command, .shift])
    static let getInfo = AppShortcut(action: "Get Info", key: "i", modifiers: [.command])
    static let settings = AppShortcut(action: "Settings", key: ",", modifiers: [.command])
    static let print = AppShortcut(action: "Print", key: "p", modifiers: [.command])
    static let quickLook = AppShortcut(action: "Quick Look", key: "y", modifiers: [.command])
    static let quickLookSpace = AppShortcut(action: "Quick Look", key: "space", modifiers: [])
    static let copy = AppShortcut(action: "Copy", key: "c", modifiers: [.command])
    static let cut = AppShortcut(action: "Cut", key: "x", modifiers: [.command])
    static let paste = AppShortcut(action: "Paste", key: "v", modifiers: [.command])
    static let moveClipboard = AppShortcut(action: "Move Clipboard Items Here", key: "v", modifiers: [.command, .option])
    static let duplicate = AppShortcut(action: "Duplicate", key: "d", modifiers: [.command])
    static let moveToBin = AppShortcut(action: "Move to Bin", key: "delete", modifiers: [.command])
    static let emptyTrash = AppShortcut(action: "Empty Trash", key: "delete", modifiers: [.command, .shift])
    static let rename = AppShortcut(action: "Rename", key: "return", modifiers: [])
    static let selectAll = AppShortcut(action: "Select All", key: "a", modifiers: [.command])
    static let toggleHidden = AppShortcut(action: "Show Hidden Files", key: ".", modifiers: [.command, .shift])
    static let desktop = AppShortcut(action: "Desktop", key: "d", modifiers: [.command, .shift])
    static let applications = AppShortcut(action: "Applications", key: "a", modifiers: [.command, .shift])
    static let utilities = AppShortcut(action: "Utilities", key: "u", modifiers: [.command, .shift])
    static let iCloudDrive = AppShortcut(action: "iCloud Drive", key: "i", modifiers: [.command, .shift])
    static let recents = AppShortcut(action: "Recents", key: "f", modifiers: [.command, .shift])
    static let downloads = AppShortcut(action: "Downloads", key: "l", modifiers: [.command, .option])
    static let documents = AppShortcut(action: "Documents", key: "o", modifiers: [.command, .shift])
    static let network = AppShortcut(action: "Network", key: "k", modifiers: [.command, .shift])
    static let computer = AppShortcut(action: "Computer", key: "c", modifiers: [.command, .shift])
    static let zoomIn = AppShortcut(action: "Zoom In", key: "+", modifiers: [.command])
    static let zoomOut = AppShortcut(action: "Zoom Out", key: "-", modifiers: [.command])

    static let all: [AppShortcut] = [
        newWindow, open, newTab, nextTab, previousTab, newFolder, newFolderWithSelection, closeTab, closeAllWindows, showOriginal, home,
        enclosingFolder, openSelected, goBack, goForward, goToFolder, connectServer, toggleSidebar, togglePathBar,
        toggleToolbar, viewOptions, grid, list, columns, gallery, terminal, search, searchWindow, quickOpen,
        getInfo, settings, print, quickLook, quickLookSpace, copy, cut, paste, moveClipboard, duplicate, moveToBin, emptyTrash, rename, selectAll,
        toggleHidden, desktop, applications, utilities, iCloudDrive, recents, downloads, documents,
        network, computer, zoomIn, zoomOut
    ]
}
