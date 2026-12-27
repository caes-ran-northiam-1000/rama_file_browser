import AppKit
import SwiftUI

/// A first-class Pin Me workspace. It reuses the browser's tab, navigation and file-operation
/// systems, while giving the pinned homepage its own overview and independent search entry point.
@MainActor
struct PinMeWindowRoot: View {
    let pinMeWindow: PinMeWindow
    let defaultViewMode: ViewMode

    @State private var windowModel: WindowModel?

    var body: some View {
        Group {
            if let windowModel {
                MainView(window: windowModel, isPinMeWindow: true)
                    .environment(\.undoManager, FileUndoCoordinator.shared.applicationUndoManager)
            } else {
                ProgressView("Opening Pin Me…")
                    .frame(minWidth: Metrics.windowMinWidth, minHeight: Metrics.windowMinHeight)
            }
        }
        .rbwmAppearance()
        .task {
            guard windowModel == nil else { return }
            try? await OperationHistoryStore.shared.markInterruptedJobs()
            try? await DurableOperationStore.shared.markInterruptedJobs()
            let initialTab = TabModel(location: .pinned, viewMode: defaultViewMode)
            windowModel = WindowModel(initialTab: initialTab, sessionID: pinMeWindow.id.uuidString)
        }
    }
}

/// Compact overview that stays above the full browser canvas while Pin Me is open.
@MainActor
struct PinMeDashboardHeader: View {
    @Bindable var tab: TabModel

    @Environment(\.openWindow) private var openWindow
    @State private var searchText = ""

    private var stats: PinMeStats {
        let folders = tab.items.filter(\.isDirectory).count
        let files = tab.items.count - folders
        let bytes = tab.items.reduce(Int64.zero) { $0 + ($1.size ?? 0) }
        return PinMeStats(total: tab.items.count, folders: folders, files: files, bytes: bytes)
    }

    private var totalStatTitle: String {
        switch tab.location {
        case .pinned: "Pinned"
        case .search: "Results"
        case .folder, .recents: "Items"
        }
    }

    private var overviewDescription: String {
        switch tab.location {
        case .pinned:
            "Your pinned places, ready to explore."
        case .search(let query):
            "Search results for “\(query.text)”. Open folders to keep exploring here."
        case .folder:
            "Browse and manage this folder with the full Rama toolset."
        case .recents:
            "Explore your recently opened files and folders."
        }
    }

    private var openInRamaTitle: String {
        switch tab.location {
        case .pinned, .recents: "Open Home in Rama"
        case .search: "Open Search Root in Rama"
        case .folder: "Open in Rama"
        }
    }

    private var currentFolderURL: URL {
        switch tab.location {
        case .folder(let url):
            url
        case .search(let query):
            query.root ?? FileManager.default.homeDirectoryForCurrentUser
        case .pinned, .recents:
            FileManager.default.homeDirectoryForCurrentUser
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.themeAccent)
                    .frame(width: 42, height: 42)
                    .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Pin Me")
                        .font(.system(size: 19, weight: .semibold))
                    Text(overviewDescription)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)

                if tab.location != .pinned {
                    Button {
                        tab.navigate(to: .pinned)
                    } label: {
                        Label("Back to Pins", systemImage: "pin")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("pinMe.backToPins")
                }

                Button {
                    openWindow(value: FolderWindow(url: currentFolderURL))
                } label: {
                    Label(openInRamaTitle, systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("pinMe.openInRama")
                .help("Open this folder in a regular Rama browser window")
            }

            if case .search = tab.location {
                HStack(spacing: 8) {
                    Label("Search results", systemImage: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.textSecondary)
                    Spacer()
                    Text("Open a folder below to continue browsing in Pin Me.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            } else {
                HStack(spacing: 8) {
                    statCard(title: totalStatTitle, value: stats.total.formatted(), symbol: tab.location == .pinned ? "pin.fill" : "square.grid.2x2")
                    statCard(title: "Folders", value: stats.folders.formatted(), symbol: "folder.fill")
                    statCard(title: "Files", value: stats.files.formatted(), symbol: "doc.fill")
                    statCard(title: "File size", value: ByteCountFormatter.string(fromByteCount: stats.bytes, countStyle: .file), symbol: "externaldrive")
                }
            }

            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.themeAccent)
                TextField("Search this Mac by name…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .submitLabel(.search)
                    .onSubmit(performGlobalSearch)
                    .accessibilityIdentifier("pinMe.search")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Pin Me search")
                }
                Button(action: performGlobalSearch) {
                    Label("Search", systemImage: "arrow.up.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("pinMe.searchSubmit")
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }

            HStack {
                Label(
                    tab.location == .pinned ? "Pinned locations" : "Current folder",
                    systemImage: tab.location == .pinned ? "square.grid.2x2" : "folder"
                )
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.textSecondary)
                Spacer()
                Text("Browse, organize, tag, move, copy and preview with the full Rama toolset.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
        }
    }

    private func statCard(title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.themeAccent)
                .frame(width: 25, height: 25)
                .background(Color.themeAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(title)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
        }
    }

    private func performGlobalSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        tab.navigate(to: .search(SearchQuery(text: query, scope: .global)))
    }
}

private struct PinMeStats {
    let total: Int
    let folders: Int
    let files: Int
    let bytes: Int64
}
