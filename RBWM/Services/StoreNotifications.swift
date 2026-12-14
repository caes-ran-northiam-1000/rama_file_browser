import Foundation

/// Store-change events keep independent window presentations in sync with shared persistence actors.
extension Notification.Name {
    static let rbwmStoreRecentsChanged = Notification.Name("rbwm.store.recentsChanged")
    static let rbwmStoreActivityChanged = Notification.Name("rbwm.store.activityChanged")
    static let rbwmStoreSavedSearchesChanged = Notification.Name("rbwm.store.savedSearchesChanged")
    static let rbwmStoreSidebarFavoritesChanged = Notification.Name("rbwm.store.sidebarFavoritesChanged")
    static let rbwmStorePinnedItemsChanged = Notification.Name("rbwm.store.pinnedItemsChanged")
    static let rbwmGitSettingsChanged = Notification.Name("rbwm.git.settingsChanged")
    static let rbwmGitStatusChanged = Notification.Name("rbwm.git.statusChanged")
}
