import AppKit
import SwiftUI

/// Main browser window. All navigation and filesystem changes are coordinated here;
/// expensive enumeration, search, Git and persistence work stays off the main actor.
struct MainView: View {
    @Bindable var window: WindowModel
    let isPinMeWindow: Bool
    @Environment(\.undoManager) var undoManager
    @Environment(\.openWindow) var openWindow
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("rbwm.textSize") var textSizeRaw = TextSize.medium.rawValue
    @AppStorage("rbwm.mainFontFace") var mainFontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.showHidden") var storedShowHidden = false
    @AppStorage("rbwm.search.mode") var searchModeRaw = SearchMode.external.rawValue
    @AppStorage("rbwm.cardSize") var storedCardSize = CardSizePreset.medium.rawValue
    @AppStorage("rbwm.cornerStyle") var storedCornerStyle = CornerStyle.medium.rawValue
    @AppStorage("rbwm.quickActionsJSON") var storedQuickActionsJSON = "[]"

    @State var panelWidth = Metrics.inspectorDefaultWidth
    @State var directoryWatcher = DirectoryWatcher()
    @State var secondaryDirectoryWatcher = DirectoryWatcher()
    @State var directoryRefreshTask: Task<Void, Never>?
    @State var directoryPollTask: Task<Void, Never>?
    @State var secondaryDirectoryRefreshTask: Task<Void, Never>?
    @State var secondaryDirectoryPollTask: Task<Void, Never>?
    @State var isNewFolderPresented = false
    @State var newFolderName = "Untitled Folder"
    @State var isNewFilePresented = false
    @State var newFileName = "Untitled"
    @State var pendingCreateFolderURL: URL?
    @State var pendingCreateTabID: UUID?
    @State var pendingFolderContentsURLs: [URL] = []
    @State var renameTarget: FileItem?
    @State var renameTabID: UUID?
    @State var renameName = ""
    @State var isRenamePresented = false
    @State var pendingTrash: [FileItem] = []
    @State var pendingTrashTabID: UUID?
    @State var isTrashConfirmationPresented = false
    @State var isEmptyTrashConfirmationPresented = false
    @State var isConnectServerPresented = false
    @State var serverAddress = ""
    @State var alertMessage: String?
    @State var isErrorPresented = false
    @State var storeNotice: String?
    @State var gitStatus: GitStatus?
    @State var commentedItemNames: Set<String> = []
    @State var commentCounts: [String: Int] = [:]
    @State var commentsIndex = CommentsStore.shared
    @State var recentActivity: [ActivityEntry] = []
    @State var fileOperationCenter = FileOperationCenter.shared
    @State var durableRecoveryJobs: [DurableCopyJob] = []
    @State var durableUndoEntries: [DurableUndoEntry] = []
    @State var isDurableRecoveryPresented = false
    @State var isConflictReviewPresented = false
    @State var conflictReviewPlan: FileConflictPlan?
    @State var pendingConflictSources: [URL] = []
    @State var pendingConflictFolder: URL?
    @State var pendingConflictTabID: UUID?
    @State var pendingConflictIsCopy = false
    @State var pendingConflictAlreadyThere: [URL] = []
    @State var pendingConflictOnSuccess: (([URL]) -> Void)?
    @State var isBatchRenamePresented = false
    @State var batchRenameURLs: [URL] = []
    @State var batchRenameTabID: UUID?
    @State var toolbarSearchModel: SearchModel?
    @State var secondaryToolbarSearchModel: SearchModel?
    @State var isQuickOpenPresented = false
    @State var pendingQuickOpenSelectionURL: URL?
    @State var quickOpenActionID = UUID()

    let activityLog: ActivityLog
    let fileSystem = FileSystemService()
    let searchService = SearchService()
    let recentsStore: RecentsStore

    init(window: WindowModel, isPinMeWindow: Bool = false) {
        self.window = window
        self.isPinMeWindow = isPinMeWindow
        recentsStore = RecentsStore.shared
        activityLog = ActivityLog.shared
    }

    var selectedTab: TabModel { window.activeBrowserTab }

    private var isTextEntryModalPresented: Bool {
        isRenamePresented || isNewFolderPresented || isNewFilePresented
            || isConnectServerPresented || isBatchRenamePresented
    }

    var body: some View {
        finalBrowserView
            .focusedValue(\.isTextInputFocused, isTextEntryModalPresented ? true : nil)
            .transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .tint(Color.themeAccent)
            .background(Color.canvasBackground.ignoresSafeArea())
            .background {
                WindowTitleAccessor(title: isPinMeWindow ? "Pin Me — Rama File Browser" : "Rama File Browser")
                    .frame(width: 0, height: 0)
            }
            .task {
                await loadDurableOperationRecovery(showPrompt: true)
            }
    }
}

private struct WindowTitleAccessor: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> WindowTitleNSView {
        let view = WindowTitleNSView()
        view.title = title
        return view
    }

    func updateNSView(_ view: WindowTitleNSView, context: Context) {
        view.title = title
    }
}

private final class WindowTitleNSView: NSView {
    var title = "" {
        didSet { window?.title = title }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.title = title
    }
}

#if DEBUG
#Preview {
    MainView(window: WindowModel(initialTab: TabModel(location: PreviewFixtures.location, viewMode: .grid)))
        .frame(width: 1200, height: 760)
}
#endif
