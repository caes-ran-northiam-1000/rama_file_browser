import Foundation

/// Store-change events keep independent window presentations in sync with shared persistence actors.
extension Notification.Name {
    static let rbwmStoreRecentsChanged = Notification.Name("rbwm.store.recentsChanged")
    static let rbwmStoreActivityChanged = Notification.Name("rbwm.store.activityChanged")
    static let rbwmStoreSearchHistoryChanged = Notification.Name("rbwm.store.searchHistoryChanged")
    static let rbwmStoreWorkspacesChanged = Notification.Name("rbwm.store.workspacesChanged")
    static let rbwmStoreSidebarFavoritesChanged = Notification.Name("rbwm.store.sidebarFavoritesChanged")
    static let rbwmStorePinnedItemsChanged = Notification.Name("rbwm.store.pinnedItemsChanged")
    static let rbwmStorePinnedTabsChanged = Notification.Name("rbwm.store.pinnedTabsChanged")
    static let rbwmGitSettingsChanged = Notification.Name("rbwm.git.settingsChanged")
    static let rbwmGitHubConnectionChanged = Notification.Name("rbwm.git.githubConnectionChanged")
    static let rbwmGitStatusChanged = Notification.Name("rbwm.git.statusChanged")
    static let rbwmFolderViewProfileChanged = Notification.Name("rbwm.folderViewProfile.changed")
    static let rbwmSmartFoldersChanged = Notification.Name("rbwm.smartFolders.changed")
}
