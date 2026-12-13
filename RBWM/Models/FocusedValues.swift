import Foundation
import SwiftUI

extension FocusedValues {
    @Entry var selectedFolderURL: URL?
    @Entry var searchRootURL: URL?
    @Entry var windowActions: WindowActions?
}

/// Actions that can be performed on the focused browser window.
struct WindowActions {
    var newTab: () -> Void
    var closeTab: () -> Void
    var reopenTab: () -> Void
    var newFolder: () -> Void
    var refresh: () -> Void
    var goHome: () -> Void
    var goUp: () -> Void
    var goRecents: () -> Void
    var toggleSidebar: () -> Void
    var togglePathBar: () -> Void
    var setViewMode: (ViewMode) -> Void
    var zoomIn: () -> Void
    var zoomOut: () -> Void
    var toggleTerminal: () -> Void
    var toggleQuickActions: () -> Void
    var toggleInfo: () -> Void
    var findDuplicates: () -> Void
    var openFolder: () -> Void
}
