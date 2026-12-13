import Foundation

enum FileItemAction {
    case open
    case openInNewTab
    case pasteIntoFolder
    case copy
    case compress
    case getInfo
    case quickActions
    case rename
    case duplicate
    case moveToBin
    case removeTag(TagColor)
    case copyPath
    case reveal
    case addTag(TagColor)
    case addToFavorites
}
