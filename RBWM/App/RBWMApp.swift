import AppKit
import SwiftUI

/// App entry point. Requires macOS 27.0 or later.
@main
struct RBWMApp: App {
    init() {
        GitHubGitAskPass.handleIfRequested()
        NSApplication.shared.servicesProvider = ServiceProvider.shared
    }

    /// UI tests can pass -rbwmStartFolder <path>; normal launches start in the home folder.
    static var startLocation: Location {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-rbwmStartFolder"), arguments.indices.contains(index + 1) {
            return .folder(URL(fileURLWithPath: arguments[index + 1]))
        }
        return .folder(FileManager.default.homeDirectoryForCurrentUser)
    }

    var body: some Scene {
        WindowGroup(String(localized: "app.title"), id: "main") {
            MainWindowRoot(startLocation: Self.startLocation, defaultViewMode: defaultViewMode)
                .rbwmAppTypography()
                .onOpenURL { url in
                    NotificationCenter.default.post(name: .rbwmOpenURLs, object: [url])
                }
        }
        // Commands are app-wide; repeating this on auxiliary scenes duplicates menu entries.
        .commands {
            AppCommands()
        }

        // Windows spawned by "Open in New Window"
        WindowGroup("Folder", for: FolderWindow.self) { $target in
            if let target {
                FolderWindowRoot(folderWindow: target, defaultViewMode: defaultViewMode)
                    .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }

        WindowGroup("Tab", for: DetachedTabWindow.self) { $target in
            if let target {
                DetachedTabWindowRoot(detachedWindow: target)
                    .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }

        // Independent search windows
        WindowGroup("Search", for: SearchWindow.self) { $target in
            if let target {
                SearchPanelView(initial: target)
                    .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_160, height: 780)

        // Dedicated Git diff windows use their own resizable canvas and layout controls.
        WindowGroup("Git Diff", for: GitDiffWindow.self) { $target in
            if let target {
                GitFileDiffSheet(
                    entry: target.entry,
                    root: target.root,
                    gitOverridePath: UserDefaults.standard.string(forKey: "rbwm.gitPathOverride"),
                    entries: target.entries,
                    initialScope: target.scope
                )
                .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_180, height: 760)

        WindowGroup("Git Commit Diff", for: GitCommitDiffWindow.self) { $target in
            if let target {
                GitCommitDetailsSheet(
                    commit: target.commit,
                    root: target.root,
                    gitOverridePath: target.gitOverridePath,
                    isExternalViewer: true
                )
                .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_180, height: 760)

        // Git is a first-class workspace and may run independently from the browser inspector.
        WindowGroup("Git", for: GitWorkspaceWindow.self) { $target in
            if let target {
                GitWorkspaceWindowRoot(target: target)
                    .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_180, height: 820)

        // Pin Me is a standalone browsing workspace, not merely a virtual folder tab.
        WindowGroup("Pin Me", for: PinMeWindow.self) { $target in
            if let target {
                PinMeWindowRoot(pinMeWindow: target, defaultViewMode: defaultViewMode)
                    .rbwmAppTypography()
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_180, height: 820)

        Settings {
            SettingsView()
                .rbwmAppTypography()
        }
    }

    private var defaultViewMode: ViewMode {
        ViewMode(rawValue: UserDefaults.standard.string(forKey: "rbwm.defaultViewMode") ?? "grid") ?? .grid
    }
}

@MainActor
private enum PinnedTabsLaunchState {
    static var restoredForProcess = false
}

/// Each WindowGroup scene gets its own stable identifier and independent browser session.
@MainActor
private struct MainWindowRoot: View {
    let startLocation: Location
    let defaultViewMode: ViewMode

    @SceneStorage("rbwm.windowSessionID") private var sessionID = UUID().uuidString
    @State private var windowModel: WindowModel?
    @State private var pinnedTabsNotice: String?

    private var effectiveSessionID: String {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-rbwmTestSessionID"),
           arguments.indices.contains(index + 1) {
            return arguments[index + 1]
        }
        #endif
        return sessionID
    }

    var body: some View {
        Group {
            if let windowModel {
                MainView(window: windowModel)
            } else {
                ProgressView()
                    .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
            }
        }
        .rbwmAppearance()
        .task {
            guard windowModel == nil else { return }
            try? await OperationHistoryStore.shared.markInterruptedJobs()
            try? await DurableOperationStore.shared.markInterruptedJobs()
            let initialTab = TabModel(location: startLocation, viewMode: defaultViewMode)
            let model = WindowModel(initialTab: initialTab, sessionID: effectiveSessionID)
            let arguments = ProcessInfo.processInfo.arguments
            let isTestLaunch = arguments.contains("-rbwmStartFolder")
                || arguments.contains("-rbwmTestSessionID")
            if !isTestLaunch, !PinnedTabsLaunchState.restoredForProcess {
                PinnedTabsLaunchState.restoredForProcess = true
                await restorePinnedTabs(into: model)
            }
            windowModel = model
        }
        .alert("Pinned Tabs", isPresented: Binding(
            get: { pinnedTabsNotice != nil },
            set: { if !$0 { pinnedTabsNotice = nil } }
        )) {
            Button("OK", role: .cancel) { pinnedTabsNotice = nil }
        } message: {
            Text(pinnedTabsNotice ?? "")
        }
    }

    private func restorePinnedTabs(into model: WindowModel) async {
        do {
            let result = try await PinnedTabStore.shared.pinnedTabs()
            if let notice = result.notice {
                pinnedTabsNotice = notice
            }
            var changed = false
            var currentSnapshots: [TabSnapshot] = []
            for snapshot in result.tabs {
                if let restoredTab = model.tabs.first(where: { $0.id == snapshot.id }) {
                    currentSnapshots.append(restoredTab.snapshot)
                } else {
                    model.tabs.append(TabModel(snapshot: snapshot))
                    currentSnapshots.append(snapshot)
                    changed = true
                }
            }
            if changed {
                model.persistSession()
            }
            try await PinnedTabStore.shared.syncSnapshots(currentSnapshots)
        } catch {
            pinnedTabsNotice = error.localizedDescription
        }
    }
}

/// Root view for folder windows opened via "Open in New Window".
@MainActor
private struct FolderWindowRoot: View {
    let folderWindow: FolderWindow
    let defaultViewMode: ViewMode

    @SceneStorage("rbwm.windowSessionID") private var sessionID = UUID().uuidString
    @State private var windowModel: WindowModel?

    var body: some View {
        Group {
            if let windowModel {
                MainView(window: windowModel)
            } else {
                ProgressView()
                    .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
            }
        }
        .rbwmAppearance()
        .task {
            guard windowModel == nil else { return }
            try? await OperationHistoryStore.shared.markInterruptedJobs()
            try? await DurableOperationStore.shared.markInterruptedJobs()
            let startLocation = Location.folder(folderWindow.url)
            let initialTab = TabModel(location: startLocation, viewMode: defaultViewMode)
            windowModel = WindowModel(initialTab: initialTab, sessionID: sessionID)
        }
    }
}

@MainActor
private struct DetachedTabWindowRoot: View {
    let detachedWindow: DetachedTabWindow

    @State private var windowModel: WindowModel?

    var body: some View {
        Group {
            if let windowModel {
                MainView(window: windowModel)
            } else {
                ProgressView()
                    .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
            }
        }
        .rbwmAppearance()
        .task {
            guard windowModel == nil else { return }
            try? await OperationHistoryStore.shared.markInterruptedJobs()
            try? await DurableOperationStore.shared.markInterruptedJobs()
            let tab = TabModel(snapshot: detachedWindow.snapshot)
            windowModel = WindowModel(initialTab: tab, sessionID: detachedWindow.id.uuidString)
        }
    }
}
