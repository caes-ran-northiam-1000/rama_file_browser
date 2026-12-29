import Foundation
import SwiftUI

extension FocusedValues {
    @Entry var selectedFolderURL: URL?
    @Entry var searchRootURL: URL?
    @Entry var windowActions: WindowActions?
    @Entry var windowCommandAvailability: WindowCommandAvailability?
    @Entry var isTextInputFocused: Bool?
    @Entry var openQuickOpen: QuickOpenAction?
    @Entry var showOperationRecovery: OperationRecoveryAction?
}

struct QuickOpenAction: Equatable {
    let id: UUID
    let perform: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

struct OperationRecoveryAction: Equatable {
    let id: UUID
    let perform: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

/// Capabilities derived from the focused tab's current selection and location.
struct WindowCommandAvailability: Equatable {
    let selectedItemCount: Int
    let visibleItemCount: Int
    let isBrowsingFolder: Bool
    let isDualPaneEnabled: Bool

    var hasSelection: Bool { selectedItemCount > 0 }
    var hasSingleSelection: Bool { selectedItemCount == 1 }
    var canSelectAll: Bool { visibleItemCount > 0 }
    var canPasteIntoLocation: Bool { isBrowsingFolder }
    var canCreateFolderWithSelection: Bool { isBrowsingFolder && hasSelection }
}

/// Actions that can be performed on the focused browser window.
struct WindowActions {
    var newTab: () -> Void
    var closeTab: () -> Void
    var reopenTab: () -> Void
    var selectNextTab: () -> Void
    var selectPreviousTab: () -> Void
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
    var openFolder: () -> Void
    var openSearchWindow: (Bool) -> Void
    var perform: (BrowserCommand) -> Void
}

enum BrowserCommand {
    case navigate(Location)
    case back
    case forward
    case openParent
    case openSelected
    case focusGoToFolder
    case connectToServer
    case toggleDualPane
    case focusPrimaryPane
    case focusSecondaryPane
    case toggleHidden
    case toggleToolbar
    case viewOptions
    case newFolderWithSelection
    case copy
    case cut
    case paste
    case movePaste
    case duplicate
    case moveToBin
    case emptyTrash
    case rename
    case selectAll
    case quickLook
    case print
    case showOriginal
}

struct QuickLookRequest {
    let tabID: UUID
    let url: URL
}

/// Gives an editable control priority over app-wide browser keyboard commands while it has focus.
private struct TextInputShortcutScope: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .focusedValue(\.isTextInputFocused, isFocused ? true : nil)
    }
}

extension View {
    func rbwmTextInputShortcutScope() -> some View {
        modifier(TextInputShortcutScope())
    }
}
