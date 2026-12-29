import AppKit
import SwiftUI

@main
struct NorthPoleGitOperationsApp: App {
    init() {
        GitHubGitAskPass.handleIfRequested()
    }

    var body: some Scene {
        WindowGroup("NorthPole Git Operations App") {
            NorthPoleMainView()
                .rbwmAppTypography()
                .frame(minWidth: 1_080, minHeight: 700)
        }
        .defaultSize(width: 1_360, height: 860)

        WindowGroup("Git Diff Viewer", for: GitDiffWindow.self) { $target in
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

        WindowGroup("Commit Diff Viewer", for: GitCommitDiffWindow.self) { $target in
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

        Settings {
            SettingsView()
                .rbwmAppTypography()
        }
    }
}
