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
                .onOpenURL { url in
                    NotificationCenter.default.post(name: .rbwmOpenURLs, object: [url])
                }
        }
        .commands {
            AppCommands()
        }

        // Windows spawned by "Open in New Window"
        WindowGroup("Folder", for: FolderWindow.self) { $target in
            if let target {
                FolderWindowRoot(folderWindow: target, defaultViewMode: defaultViewMode)
            } else {
                EmptyView()
            }
        }
        .commands {
            AppCommands()
        }

        WindowGroup("Tab", for: DetachedTabWindow.self) { $target in
            if let target {
                DetachedTabWindowRoot(detachedWindow: target)
            } else {
                EmptyView()
            }
        }
        .commands {
            AppCommands()
        }

        // Independent search windows
        WindowGroup("Search", for: SearchWindow.self) { $target in
            if let target {
                SearchPanelView(initial: target)
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_160, height: 780)
        .commands {
            AppCommands()
        }

        // Dedicated Git diff windows use their own resizable canvas and layout controls.
        WindowGroup("Git Diff", for: GitDiffWindow.self) { $target in
            if let target {
                GitFileDiffSheet(
                    entry: target.entry,
                    root: target.root,
                    gitOverridePath: UserDefaults.standard.string(forKey: "rbwm.gitPathOverride")
                )
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_180, height: 760)
        .commands {
            AppCommands()
        }

        // Pin Me is a standalone browsing workspace, not merely a virtual folder tab.
        WindowGroup("Pin Me", for: PinMeWindow.self) { $target in
            if let target {
                PinMeWindowRoot(pinMeWindow: target, defaultViewMode: defaultViewMode)
            } else {
                EmptyView()
            }
        }
        .defaultSize(width: 1_180, height: 820)
        .commands {
            AppCommands()
        }

        Settings {
            SettingsView()
        }
    }

    private var defaultViewMode: ViewMode {
        ViewMode(rawValue: UserDefaults.standard.string(forKey: "rbwm.defaultViewMode") ?? "grid") ?? .grid
    }
}

/// Each WindowGroup scene gets its own stable identifier and independent browser session.
@MainActor
private struct MainWindowRoot: View {
    let startLocation: Location
    let defaultViewMode: ViewMode

    @SceneStorage("rbwm.windowSessionID") private var sessionID = UUID().uuidString
    @State private var windowModel: WindowModel?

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
                    .environment(\.undoManager, FileUndoCoordinator.shared.applicationUndoManager)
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
            windowModel = WindowModel(initialTab: initialTab, sessionID: effectiveSessionID)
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
                    .environment(\.undoManager, FileUndoCoordinator.shared.applicationUndoManager)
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
                    .environment(\.undoManager, FileUndoCoordinator.shared.applicationUndoManager)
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
