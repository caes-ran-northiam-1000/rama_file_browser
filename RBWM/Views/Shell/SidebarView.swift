import SwiftUI

/// Sidebar (design part 2, brief §9.3). Every row opens a real location in the current tab.
/// A mounted volume with its display name resolved once, not on every render.
private struct SidebarVolume: Identifiable {
    let url: URL
    let name: String
    var id: URL { url }
}

struct SidebarView: View {
    let current: Location
    let savedSearches: [SavedSearch]
    let onSelect: (Location) -> Void
    let onDeleteSavedSearch: (SavedSearch) -> Void
    let onDropIntoFavorite: ([URL], URL) -> Void

    @Environment(\.rbwmTextScale) private var textScale
    @Environment(\.rbwmFontFace) private var fontFace
    @AppStorage("rbwm.sidebar.navigationExpanded") private var navigationExpanded = true
    @AppStorage("rbwm.sidebar.devicesExpanded") private var devicesExpanded = true
    @AppStorage("rbwm.sidebar.ramaExpanded") private var ramaExpanded = true
    @AppStorage("rbwm.sidebar.favoritesExpanded") private var favoritesExpanded = true
    @AppStorage("rbwm.sidebar.recentExpanded") private var recentExpanded = true
    @AppStorage("rbwm.sidebar.smartFoldersExpanded") private var smartFoldersExpanded = true
    @State private var volumes: [SidebarVolume] = []
    @State private var favoriteNames: [URL: String] = [:]
    @State private var customFavorites: [URL] = []
    @State private var favoriteMessage: String?
    @State private var favoriteStore = SidebarStore.shared
    @State private var hoveredLocation: Location?

    private struct FolderShortcut: Identifiable {
        let title: String
        let url: URL
        var id: URL { url }
    }

    /// Favorites from design part 2. Drag-to-add is specified in D22 to D26.
    private static let favorites: [FolderShortcut] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            FolderShortcut(title: "Home", url: home),
            FolderShortcut(title: "Desktop", url: home.appendingPathComponent("Desktop")),
            FolderShortcut(title: "Documents", url: home.appendingPathComponent("Documents")),
            FolderShortcut(title: "Downloads", url: home.appendingPathComponent("Downloads")),
            FolderShortcut(title: "Pictures", url: home.appendingPathComponent("Pictures")),
            FolderShortcut(title: "Music", url: home.appendingPathComponent("Music")),
            FolderShortcut(title: "Movies", url: home.appendingPathComponent("Movies")),
            FolderShortcut(title: "Applications", url: URL(fileURLWithPath: "/Applications"))
        ]
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Button { navigationExpanded.toggle() } label: {
                    HStack {
                        Text("NAVIGATION")
                            .font(MainFontCatalog.font(faceName: fontFace, size: 11, weight: .semibold))
                        Spacer()
                        Image(systemName: navigationExpanded ? "chevron.down" : "chevron.right")
                            .font(MainFontCatalog.font(faceName: fontFace, size: 11))
                    }
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)

                if navigationExpanded {
                    sectionHeader("Devices", expanded: $devicesExpanded)
                    if devicesExpanded {
                        ForEach(volumes) { volume in
                            row(volume.name, symbol: "externaldrive", location: .folder(volume.url))
                        }
                    }

                    sectionHeader("Rama", expanded: $ramaExpanded)
                    if ramaExpanded {
                        row("Pin Me Homepage", symbol: "pin", location: .pinned)
                    }

                    sectionHeader("Favorites", expanded: $favoritesExpanded)
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !urls.isEmpty else { return false }
                            Task { await addFavorites(urls) }
                            return true
                        }
                    if favoritesExpanded {
                        ForEach(Self.favorites) { shortcut in
                            row(shortcut.title, symbol: "folder", location: .folder(shortcut.url))
                        }
                        ForEach(customFavorites, id: \.self) { favorite in
                            row(favoriteNames[favorite] ?? favorite.lastPathComponent, symbol: "folder.badge.plus", location: .folder(favorite))
                                .draggable(favorite)
                                .dropDestination(for: URL.self) { urls, _ in
                                    guard let source = urls.first else { return false }
                                    if customFavorites.contains(source) {
                                        Task { await moveFavorite(source, before: favorite) }
                                    } else {
                                        onDropIntoFavorite(urls, favorite)
                                    }
                                    return true
                                }
                                .contextMenu {
                                    Button("Remove from Favorites", role: .destructive) {
                                        Task { await removeFavorite(favorite) }
                                    }
                                }
                        }
                    }

                    sectionHeader("Recent", expanded: $recentExpanded)
                    if recentExpanded {
                        row("Recent", symbol: "clock", location: .recents)
                    }

                    sectionHeader("Smart Folders", expanded: $smartFoldersExpanded)
                    if smartFoldersExpanded {
                        ForEach(savedSearches) { savedSearch in
                            row(savedSearch.name, symbol: "folder.badge.magnifyingglass", location: .smartFolder(savedSearch))
                                .contextMenu {
                                    Button("Delete Smart Folder", role: .destructive) {
                                        onDeleteSavedSearch(savedSearch)
                                    }
                                }
                        }
                    }

                }
            }
            .padding(8)
        }
        .background(Color.sidePanelBackground)
        .clipShape(
            UnevenRoundedRectangle(
                cornerRadii: .init(topLeading: 0, bottomLeading: 0, bottomTrailing: 0, topTrailing: 12),
                style: .continuous
            )
        )
        .frame(maxHeight: .infinity)
        .accessibilityIdentifier("sidebar")
        .task {
            volumes = await Self.loadVolumes()
            do {
                try await favoriteStore.load()
                await reloadFavorites()
            } catch {
                favoriteMessage = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreSidebarFavoritesChanged)) { _ in
            Task { await reloadFavorites() }
        }
        .alert("Favorites", isPresented: Binding(
            get: { favoriteMessage != nil },
            set: { if !$0 { favoriteMessage = nil } }
        )) {
            Button("OK", role: .cancel) { favoriteMessage = nil }
        } message: {
            Text(favoriteMessage ?? "")
        }
    }

    /// Reloads favorites and resolves their display names off the main actor.
    private func reloadFavorites() async {
        let urls = await favoriteStore.urls()
        customFavorites = urls
        favoriteNames = await Task.detached { () -> [URL: String] in
            Dictionary(urls.map { ($0, FileManager.default.displayName(atPath: $0.path)) },
                       uniquingKeysWith: { first, _ in first })
        }.value
    }

    private func addFavorites(_ urls: [URL]) async {
        do {
            for url in urls {
                try await favoriteStore.add(url)
            }
            await reloadFavorites()
        } catch {
            favoriteMessage = error.localizedDescription
        }
    }

    private func removeFavorite(_ url: URL) async {
        do {
            try await favoriteStore.remove(url)
            await reloadFavorites()
        } catch {
            favoriteMessage = error.localizedDescription
        }
    }

    private func moveFavorite(_ source: URL, before destination: URL) async {
        do {
            try await favoriteStore.move(source, before: destination)
            await reloadFavorites()
        } catch {
            favoriteMessage = error.localizedDescription
        }
    }

    private func sectionHeader(_ text: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack {
                Text(text)
                    .font(MainFontCatalog.font(faceName: fontFace, size: 12))
                Spacer()
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(MainFontCatalog.font(faceName: fontFace, size: 10))
            }
            .foregroundStyle(Color.textSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
        .padding(.top, 10)
        .padding(.horizontal, 8)
    }

    private func row(_ title: String, symbol: String, location: Location) -> some View {
        let isCurrent = current == location
        let isHovered = hoveredLocation == location
        return HStack(spacing: 6) {
            if symbol == "folder" || symbol == "folder.badge.plus" {
                SystemFolderIcon(size: 15)
            } else {
                Image(systemName: symbol)
            }
            Text(title)
                .font(MainFontCatalog.font(
                    faceName: fontFace,
                    size: 15.6 * textScale,
                    weight: isCurrent ? .semibold : .regular
                ))
                .foregroundStyle(Color.textPrimary)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isCurrent ? Color.cardSelected : isHovered ? Color.cardHover : Color.clear,
            in: Capsule()
        )
        .onTapGesture { onSelect(location) }
        .onHover { hovered in
            hoveredLocation = hovered ? location : (hoveredLocation == location ? nil : hoveredLocation)
        }
    }

    /// Mount enumeration and display names run off the main thread (brief §1).
    private static func loadVolumes() async -> [SidebarVolume] {
        await Task.detached { () -> [SidebarVolume] in
            let mounted = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: nil,
                options: [.skipHiddenVolumes]
            ) ?? []
            return mounted
                .sorted { $0.path == "/" || $0.path < $1.path }
                .map { SidebarVolume(url: $0, name: FileManager.default.displayName(atPath: $0.path)) }
        }.value
    }
}

#if DEBUG
#Preview {
    SidebarView(current: PreviewFixtures.location, savedSearches: [], onSelect: { _ in },
                onDeleteSavedSearch: { _ in }, onDropIntoFavorite: { _, _ in })
        .frame(width: 250, height: 600)
}
#endif
