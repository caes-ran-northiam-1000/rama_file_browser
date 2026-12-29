import Foundation

enum FileItemAction {
    case open
    case openInNewTab
    case openWith(URL)
    case openInTerminal
    case pasteIntoFolder
    case copy
    case compress
    case getInfo
    case quickActions
    case rename
    case duplicate
    case moveToBin
    case copyPath
    case toggleFinderTag(String)
    case clearFinderTags
    case reveal
    case addToFavorites
    case pin
    case unpin
}
