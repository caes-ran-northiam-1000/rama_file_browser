import AppKit
import SwiftUI

/// Sidebar (design part 2, brief §9.3). Every row opens a real location in the current tab.
/// A mounted volume with its display name resolved once, not on every render.
private struct SidebarVolume: Identifiable, Sendable {
    let url: URL
    let name: String
    let isEjectable: Bool
    var id: URL { url }
}

struct SidebarView: View {
    let current: Location
    let onSelect: (Location) -> Void
    let onDropIntoFavorite: ([URL], URL, Bool) -> Void

    @Environment(\.rbwmTextScale) private var textScale
    @Environment(\.rbwmFontFace) private var fontFace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    @Environment(FolderColorStore.self) private var folderColors
    @AppStorage("rbwm.sidebar.navigationExpanded") private var navigationExpanded = true
    @AppStorage("rbwm.sidebar.devicesExpanded") private var devicesExpanded = true
    @AppStorage("rbwm.sidebar.ramaExpanded") private var ramaExpanded = true
    @AppStorage("rbwm.sidebar.favoritesExpanded") private var favoritesExpanded = true
    @AppStorage("rbwm.sidebar.recentExpanded") private var recentExpanded = true
    @State private var volumes: [SidebarVolume] = []
    @State private var ejectingVolumePaths = Set<String>()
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
                    }
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Navigation")
                .accessibilityValue(navigationExpanded ? "Expanded" : "Collapsed")

                if navigationExpanded {
                    VStack(alignment: .leading, spacing: 2) {
                    sectionHeader("Devices", expanded: $devicesExpanded)
                    Group {
                        if devicesExpanded {
                            ForEach(volumes) { volume in
                                row(
                                    volume.name,
                                    symbol: "externaldrive",
                                    location: .folder(volume.url),
                                    ejectAction: volume.isEjectable ? { ejectVolume(volume) } : nil,
                                    isEjecting: ejectingVolumePaths.contains(volume.url.standardizedFileURL.path)
                                )
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))

                    sectionHeader("Rama", expanded: $ramaExpanded)
                    Group {
                        if ramaExpanded {
                            row("Pin Me Homepage", symbol: "pin", location: .pinned, opensPinMe: true)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))

                    sectionHeader("Favorites", expanded: $favoritesExpanded)
                        .rbwmFileDropTarget(
                            validateDrop: { urls in
                                urls.allSatisfy { url in
                                    var isDirectory: ObjCBool = false
                                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                                        && isDirectory.boolValue
                                }
                            },
                            onDrop: { urls in
                                Task { await addFavorites(urls) }
                            }
                        )
                    Group {
                        if favoritesExpanded {
                            ForEach(Self.favorites) { shortcut in
                                row(shortcut.title, symbol: "folder", location: .folder(shortcut.url))
                            }
                            ForEach(customFavorites, id: \.self) { favorite in
                                row(
                                    favoriteNames[favorite] ?? favorite.lastPathComponent,
                                    symbol: "folder.badge.plus",
                                    location: .folder(favorite),
                                    isCustomFavorite: true
                                )
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))

                    sectionHeader("Recent", expanded: $recentExpanded)
                    Group {
                        if recentExpanded {
                            row("Recent", symbol: "clock", location: .recents)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(8)
        }
        .rbwmAnimate(
            "\(navigationExpanded)|\(devicesExpanded)|\(ramaExpanded)|\(favoritesExpanded)|\(recentExpanded)",
            using: RBWMMotion.disclosure
        )
        .background(
            Color.sidePanelBackground,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .padding(8)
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
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            Task { volumes = await Self.loadVolumes() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            Task { volumes = await Self.loadVolumes() }
        }
        .alert("Sidebar", isPresented: Binding(
            get: { favoriteMessage != nil },
            set: { if !$0 { favoriteMessage = nil } }
        )) {
            Button("OK", role: .cancel) { favoriteMessage = nil }
        } message: {
            Text(favoriteMessage ?? "")
        }
    }

    private func ejectVolume(_ volume: SidebarVolume) {
        let volumeURL = volume.url
        let volumeName = volume.name
        let volumePath = volumeURL.standardizedFileURL.path
        guard volume.isEjectable, ejectingVolumePaths.insert(volumePath).inserted else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: volumeURL)
                }.value
                if case .folder(let activeURL) = current {
                    let activePath = activeURL.standardizedFileURL.path
                    if activePath == volumePath || activePath.hasPrefix(volumePath + "/") {
                        onSelect(.folder(FileManager.default.homeDirectoryForCurrentUser))
                    }
                }
                volumes = await Self.loadVolumes()
            } catch {
                favoriteMessage = "Could not eject \(volumeName): \(error.localizedDescription)"
            }
            ejectingVolumePaths.remove(volumePath)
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

    @MainActor
    private func addFavorites(_ urls: [URL]) async {
        var failures: [String] = []
        var knownPaths = Set((await favoriteStore.urls()).map { $0.standardizedFileURL.path })
        var addedFolders: [URL] = []
        for url in FileURLBatch(urls: urls).urls {
            do {
                try await favoriteStore.add(url)
                if knownPaths.insert(url.standardizedFileURL.path).inserted {
                    addedFolders.append(url)
                }
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !addedFolders.isEmpty {
            let operations = addedFolders.map {
                sidebarFavoriteUndoCommand($0, currentStateIsAdded: true)
            }
            FileUndoCoordinator.shared.register(
                UndoableOperation.grouped(label: "Add to Favorites", operations: operations),
                with: undoManager
            )
        }
        await reloadFavorites()
        if !failures.isEmpty {
            favoriteMessage = failures.joined(separator: "\n")
        }
    }

    @MainActor
    private func removeFavorite(_ url: URL) async {
        do {
            let wasFavorite = (await favoriteStore.urls()).contains {
                $0.standardizedFileURL == url.standardizedFileURL
            }
            try await favoriteStore.remove(url)
            if wasFavorite {
                FileUndoCoordinator.shared.register(
                    sidebarFavoriteUndoCommand(url, currentStateIsAdded: false),
                    with: undoManager
                )
            }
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
            }
            .foregroundStyle(Color.textSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
        .padding(.top, 10)
        .padding(.horizontal, 8)
    }

    // swiftlint:disable:next function_body_length
    private func row(
        _ title: String,
        symbol: String,
        location: Location,
        isCustomFavorite: Bool = false,
        opensPinMe: Bool = false,
        ejectAction: (() -> Void)? = nil,
        isEjecting: Bool = false
    ) -> some View {
        let isCurrent = current == location
        let isHovered = hoveredLocation == location
        let folderURL = Self.folderURL(for: location)
        let row = HStack(spacing: 6) {
            if let folderURL, let color = folderColors.color(for: folderURL) {
                Circle().fill(color.swatch).frame(width: 7, height: 7)
            }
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
            if ejectAction != nil {
                if isEjecting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "eject")
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary.opacity(0.7))
                        .help("Right-click to eject")
                }
            }
            if let folderURL {
                NativeFileDragHandle(urls: [folderURL])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isCurrent ? Color.cardSelected : isHovered ? Color.cardHover : Color.clear,
            in: Capsule()
        )
        .overlay {
            if isCurrent {
                Capsule().strokeBorder(Color.themeAccent.opacity(0.72), lineWidth: 1)
            }
        }
        .contentShape(Capsule())
        .onTapGesture {
            if opensPinMe {
                openWindow(value: PinMeWindow())
            } else {
                onSelect(location)
            }
        }
        .onHover { hovered in
            hoveredLocation = hovered ? location : (hoveredLocation == location ? nil : hoveredLocation)
        }
        .rbwmAnimate("\(isCurrent)|\(isHovered)", using: isCurrent ? RBWMMotion.selection : RBWMMotion.hover)

        return Group {
            if let folderURL {
                row
                    .draggable(
                        FileURLBatch(urls: [folderURL]),
                        preview: { FileDragPreview(urls: [folderURL]) }
                    )
                    .rbwmFileDropTarget(
                        destination: folderURL,
                        validateDrop: { urls in
                            urls.allSatisfy { source in
                                if isCustomFavorite && customFavorites.contains(source.standardizedFileURL) {
                                    return true
                                }
                                return (try? FileOperations.validateTransfer(source, into: folderURL)) != nil
                            }
                        },
                        onDrop: { urls in
                            let copy = NSApp.currentEvent?.modifierFlags.contains(.option) == true
                            _ = handleDrop(urls, on: location, isCustomFavorite: isCustomFavorite, copy: copy)
                        }
                    )
            } else {
                row
            }
        }
        .contextMenu {
            sidebarContextMenu(for: location, isCustomFavorite: isCustomFavorite)
            if let ejectAction {
                Divider()
                Button("Eject", systemImage: "eject") { ejectAction() }
                    .disabled(isEjecting)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(folderURL == nil
                           ? "Click to open. Right-click for actions."
                           : "Click to open. Right-click for actions. Drop files or folders here to move them into this folder.")
    }

    @ViewBuilder
    private func sidebarContextMenu(for location: Location, isCustomFavorite: Bool) -> some View {
        switch location {
        case .folder(let url):
            Button("Open") { onSelect(location) }
            Button("Open in New Window", systemImage: "macwindow") {
                openWindow(value: FolderWindow(url: url))
            }
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Button("Copy Path", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
            Divider()
            if isCustomFavorite {
                Button("Remove from Favorites", systemImage: "star.slash", role: .destructive) {
                    Task { await removeFavorite(url) }
                }
            } else {
                Button("Add to Favorites", systemImage: "star") {
                    Task { await addFavorites([url]) }
                }
            }
            FolderColorMenu(url: url)
        case .pinned:
            Button("Open Pin Me Window", systemImage: "macwindow") {
                openWindow(value: PinMeWindow())
            }
        case .recents:
            Button("Open Recent Items") { onSelect(location) }
        case .search:
            Button("Open Search") { onSelect(location) }
        }
    }

    private func handleDrop(
        _ urls: [URL],
        on location: Location,
        isCustomFavorite: Bool,
        copy: Bool
    ) -> Bool {
        guard let destination = Self.folderURL(for: location), !urls.isEmpty else { return false }
        if isCustomFavorite, urls.count == 1,
           customFavorites.contains(urls[0].standardizedFileURL) {
            Task { await moveFavorite(urls[0], before: destination) }
        } else {
            onDropIntoFavorite(urls, destination, copy)
        }
        return true
    }

    private static func folderURL(for location: Location) -> URL? {
        guard case .folder(let url) = location else { return nil }
        return url
    }

    /// Mount enumeration and display names run off the main thread (brief §1).
    private static func loadVolumes() async -> [SidebarVolume] {
        await Task.detached { () -> [SidebarVolume] in
            let resourceKeys: Set<URLResourceKey> = [.volumeIsEjectableKey]
            let mounted = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: Array(resourceKeys),
                options: [.skipHiddenVolumes]
            ) ?? []
            return mounted
                .sorted { $0.path == "/" || $0.path < $1.path }
                .map { url in
                    let values = try? url.resourceValues(forKeys: resourceKeys)
                    return SidebarVolume(
                        url: url,
                        name: FileManager.default.displayName(atPath: url.path),
                        isEjectable: values?.volumeIsEjectable == true
                    )
                }
        }.value
    }
}

#if DEBUG
#Preview {
    SidebarView(current: PreviewFixtures.location, onSelect: { _ in }, onDropIntoFavorite: { _, _, _ in })
        .environment(FolderColorStore.shared)
        .frame(width: 250, height: 600)
}
#endif
