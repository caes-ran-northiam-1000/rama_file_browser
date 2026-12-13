import AppKit
import SwiftUI

/// Main browser window. All navigation and filesystem changes are coordinated here;
/// expensive enumeration, search, Git and persistence work stays off the main actor.
struct MainView: View {
    @Bindable var window: WindowModel
    @Environment(\.undoManager) var undoManager
    @AppStorage("rbwm.textSize") var textSizeRaw = TextSize.medium.rawValue
    @AppStorage("rbwm.showHidden") var storedShowHidden = false
    @AppStorage("rbwm.cardSize") var storedCardSize = CardSizePreset.medium.rawValue
    @AppStorage("rbwm.cornerStyle") var storedCornerStyle = CornerStyle.medium.rawValue
    @AppStorage("rbwm.quickActionsJSON") var storedQuickActionsJSON = "[]"

    @State var sidebarWidth = Metrics.sidebarIdealWidth
    @State var panelWidth = Metrics.inspectorDefaultWidth
    @State var directoryWatcher = DirectoryWatcher()
    @State var secondaryDirectoryWatcher = DirectoryWatcher()
    @State var secondaryDirectoryRefreshTask: Task<Void, Never>?
    @State var directoryRefreshTask: Task<Void, Never>?
    @State var isNewFolderPresented = false
    @State var newFolderName = "Untitled Folder"
    @State var isNewFilePresented = false
    @State var newFileName = "Untitled"
    @State var pendingCreateFolderURL: URL?
    @State var pendingCreateTabID: UUID?
    @State var renameTarget: FileItem?
    @State var renameTabID: UUID?
    @State var renameName = ""
    @State var isRenamePresented = false
    @State var pendingTrash: FileItem?
    @State var pendingTrashTabID: UUID?
    @State var isTrashConfirmationPresented = false
    @State var alertMessage: String?
    @State var isErrorPresented = false
    @State var storeNotice: String?
    @State var commentedItemNames: Set<String> = []
    @State var commentCounts: [String: Int] = [:]
    @State var commentsIndex = CommentsStore.shared
    @State var recentActivity: [ActivityEntry] = []
    @State var savedSearches: [SavedSearch] = []
    @State var fileOperationCenter = FileOperationCenter()
    @State var isBatchRenamePresented = false
    @State var batchRenameURLs: [URL] = []
    @State var batchRenameTabID: UUID?

    let activityLog: ActivityLog
    let fileSystem = FileSystemService()
    let searchService = SearchService()
    let recentsStore: RecentsStore
    let collectionsStore: CollectionsStore
    let savedSearchStore: SavedSearchStore

    init(window: WindowModel) {
        self.window = window
        recentsStore = RecentsStore.shared
        collectionsStore = CollectionsStore.shared
        activityLog = ActivityLog.shared
        savedSearchStore = SavedSearchStore.shared
    }

    var selectedTab: TabModel { window.activeTab }
    var primaryTab: TabModel { window.primaryTab }

    var body: some View {
        finalBrowserView
    }
}

#if DEBUG
#Preview {
    MainView(window: WindowModel(initialTab: TabModel(location: PreviewFixtures.location, viewMode: .grid)))
        .frame(width: 1200, height: 760)
}
#endif
