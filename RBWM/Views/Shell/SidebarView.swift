import SwiftUI

/// Sidebar (design part 2, brief §9.3). Every row opens a real location in the current tab.
struct SidebarView: View {
    let current: Location
    let savedSearches: [SavedSearch]
    let onSelect: (Location) -> Void
    let onDeleteSavedSearch: (SavedSearch) -> Void
    let onDropIntoFavorite: ([URL], URL) -> Void

    @Environment(\.rbwmTextScale) private var textScale
    @State private var navigationExpanded = true
    @State private var volumes: [URL] = []
    @State private var customFavorites: [URL] = []
    @State private var favoriteMessage: String?
    @State private var favoriteStore = SidebarStore.shared
    @State private var hoveredLocation: Location?

    private struct FolderShortcut: Identifiable {
        let title: String
        let url: URL
        var id: URL { url }
    }

    private struct TagShortcut: Identifiable {
        let alias: String
        let color: TagColor
        var id: String { alias }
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

    /// Tag aliases from D7. Each one opens the standard Finder color.
    private static let tags: [TagShortcut] = [
        TagShortcut(alias: "Important", color: .red),
        TagShortcut(alias: "Work", color: .orange),
        TagShortcut(alias: "Personal", color: .yellow),
        TagShortcut(alias: "Complete", color: .green),
        TagShortcut(alias: "Archive", color: .blue),
        TagShortcut(alias: "Review", color: .purple)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Button { navigationExpanded.toggle() } label: {
                    HStack {
                        Text("NAVIGATION").font(.caption2.weight(.semibold))
                        Spacer()
                        Image(systemName: navigationExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                    }
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)

                if navigationExpanded {
                    sectionTitle("Devices")
                    ForEach(volumes, id: \.self) { url in
                        row(FileManager.default.displayName(atPath: url.path), symbol: "externaldrive",
                            location: .folder(url))
                    }

                    Text("Favorites")
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.top, 10)
                        .padding(.horizontal, 8)
                        .dropDestination(for: URL.self) { urls, _ in
                            guard let url = urls.first else { return false }
                            Task { await addFavorite(url) }
                            return true
                        }
                    ForEach(Self.favorites) { shortcut in
                        row(shortcut.title, symbol: "folder", location: .folder(shortcut.url))
                    }
                    ForEach(customFavorites, id: \.self) { favorite in
                        row(FileManager.default.displayName(atPath: favorite.path), symbol: "folder.badge.plus", location: .folder(favorite))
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

                    sectionTitle("Recent")
                    row("Recent", symbol: "clock", location: .recents)

                    sectionTitle("Collections")
                    row("Starred", symbol: "star", location: .starred)
                    row("Pinned", symbol: "pin", location: .pinned)

                    sectionTitle("Smart Folders")
                    ForEach(savedSearches) { savedSearch in
                        row(savedSearch.name, symbol: "folder.badge.magnifyingglass", location: .smartFolder(savedSearch))
                            .contextMenu {
                                Button("Delete Smart Folder", role: .destructive) {
                                    onDeleteSavedSearch(savedSearch)
                                }
                            }
                    }

                    sectionTitle("Tags")
                    ForEach(Self.tags) { tag in
                        row(tag.alias, symbol: "tag", location: .tag(TagService.finderName(for: tag.color)))
                    }
                }
            }
            .padding(8)
        }
        .frame(maxHeight: .infinity)
        .accessibilityIdentifier("sidebar")
        .task {
            volumes = await Self.loadVolumes()
            do {
                try await favoriteStore.load()
                customFavorites = await favoriteStore.urls()
            } catch {
                favoriteMessage = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreSidebarFavoritesChanged)) { _ in
            Task { customFavorites = await favoriteStore.urls() }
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

    private func addFavorite(_ url: URL) async {
        do {
            try await favoriteStore.add(url)
            customFavorites = await favoriteStore.urls()
        } catch {
            favoriteMessage = error.localizedDescription
        }
    }

    private func removeFavorite(_ url: URL) async {
        do {
            try await favoriteStore.remove(url)
            customFavorites = await favoriteStore.urls()
        } catch {
            favoriteMessage = error.localizedDescription
        }
    }

    private func moveFavorite(_ source: URL, before destination: URL) async {
        do {
            try await favoriteStore.move(source, before: destination)
            customFavorites = await favoriteStore.urls()
        } catch {
            favoriteMessage = error.localizedDescription
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Color.textSecondary)
            .padding(.top, 10)
            .padding(.horizontal, 8)
    }

    private func row(_ title: String, symbol: String, location: Location) -> some View {
        let isCurrent = current == location
        let isHovered = hoveredLocation == location
        return Button { onSelect(location) } label: {
            Label {
                Text(title)
            } icon: {
                if symbol == "folder" || symbol == "folder.badge.plus" {
                    FileGlyph(glyph: FileGlyphMapping.folder, size: 15)
                } else {
                    Image(systemName: symbol)
                }
            }
                .font(.system(size: 13 * textScale, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(Color.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            isCurrent ? Color.cardSelected : isHovered ? Color.cardHover : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .onHover { hovered in
            hoveredLocation = hovered ? location : (hoveredLocation == location ? nil : hoveredLocation)
        }
    }

    /// Mount enumeration runs off the main thread (brief §1).
    private static func loadVolumes() async -> [URL] {
        await Task.detached { () -> [URL] in
            let mounted = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: nil,
                options: [.skipHiddenVolumes]
            ) ?? []
            return mounted.sorted { $0.path == "/" || $0.path < $1.path }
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
