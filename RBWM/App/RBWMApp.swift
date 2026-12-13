import AppKit
import SwiftUI

/// App entry point. Requires macOS 26.0 or later.
@main
struct RBWMApp: App {
    init() {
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
            MainView(window: WindowModel(initialTab: TabModel(location: Self.startLocation, viewMode: defaultViewMode)))
                .onOpenURL { url in
                    NotificationCenter.default.post(name: .rbwmOpenURLs, object: [url])
                }
        }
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
