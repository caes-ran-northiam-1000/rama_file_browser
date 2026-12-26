import AppKit
import SwiftUI

struct FileItemContextMenu: View {
    let item: FileItem
    let onAction: (FileItem, FileItemAction) -> Void
    let onQuickLook: ((FileItem) -> Void)?
    var isPinned = false
    @Environment(\.openWindow) private var openWindow

    private func applicationDisplayName(for url: URL) -> String {
        let bundle = Bundle(url: url)
        return bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? FileManager.default.displayName(atPath: url.path)
    }

    var body: some View {
        Button(isPinned ? "Unpin" : "Pin me", systemImage: isPinned ? "pin.slash" : "pin") {
            onAction(item, isPinned ? .unpin : .pin)
        }
        if item.isDirectory {
            FolderColorMenu(url: item.url)
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                onAction(item, .openInNewTab)
            }
            Button("Open in New Window", systemImage: "square.split.2x1") {
                openWindow(value: FolderWindow(url: item.url))
            }
            Button("Open in New Terminal", systemImage: "terminal") {
                onAction(item, .openInTerminal)
            }
            Button("Add to Favorites", systemImage: "star") {
                onAction(item, .addToFavorites)
            }
            Button("Paste Item", systemImage: "doc.on.clipboard") {
                onAction(item, .pasteIntoFolder)
            }
            Divider()
        }
        Button("Open") { onAction(item, .open) }
        if let onQuickLook {
            Button("Quick Look", systemImage: "eye") {
                onQuickLook(item)
            }
        }
        Button("Move to Bin", systemImage: "trash", role: .destructive) {
            onAction(item, .moveToBin)
        }
        Divider()
        Button("Get Info", systemImage: "info.circle") { onAction(item, .getInfo) }
        Button("Rename…", systemImage: "pencil") { onAction(item, .rename) }
        Button("Compress", systemImage: "archivebox") { onAction(item, .compress) }
        Button("Duplicate", systemImage: "plus.square.on.square") { onAction(item, .duplicate) }
        Button("Copy", systemImage: "doc.on.doc") { onAction(item, .copy) }
        ShareLink(item: item.url) {
            Label("Share…", systemImage: "square.and.arrow.up")
        }
        Button("Quick Actions", systemImage: "bolt") { onAction(item, .quickActions) }
        Button("Reveal in Finder") { onAction(item, .reveal) }
        Button("Copy Path") { onAction(item, .copyPath) }
        Menu("Finder Tags", systemImage: "tag") {
            ForEach(FinderTagService.standardTags, id: \.self) { tagName in
                Button {
                    onAction(item, .toggleFinderTag(tagName))
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Color(nsColor: FinderTagService.color(for: tagName))).frame(width: 9, height: 9)
                        Text(tagName)
                        if FinderTagService.currentTags(on: item.url).contains(where: { $0.caseInsensitiveCompare(tagName) == .orderedSame }) {
                            Spacer()
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Button("Clear Finder Tags", systemImage: "xmark.circle") {
                onAction(item, .clearFinderTags)
            }
            .disabled(FinderTagService.currentTags(on: item.url).isEmpty)
        }
        if !item.isDirectory {
            let applications = NSWorkspace.shared.urlsForApplications(toOpen: item.url).sorted {
                applicationDisplayName(for: $0).localizedStandardCompare(applicationDisplayName(for: $1)) == .orderedAscending
            }
            if !applications.isEmpty {
                Menu("Open With", systemImage: "app") {
                    ForEach(applications, id: \.self) { applicationURL in
                        Button(applicationDisplayName(for: applicationURL)) {
                            onAction(item, .openWith(applicationURL))
                        }
                    }
                }
            }
        }
    }

}

struct FolderBackgroundContextMenu: View {
    let folderURL: URL
    let onAction: (FolderBackgroundAction, URL) -> Void

    private var canPasteFiles: Bool {
        NSPasteboard.general.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
    }

    var body: some View {
        Button("New Folder…", systemImage: "folder.badge.plus") {
            onAction(.newFolder, folderURL)
        }
        Button("New File…", systemImage: "doc.badge.plus") {
            onAction(.newFile, folderURL)
        }
        Button("Paste", systemImage: "doc.on.clipboard") {
            onAction(.paste, folderURL)
        }
        .disabled(!canPasteFiles)
        Divider()
        Button("Get Info", systemImage: "info.circle") {
            onAction(.getInfo, folderURL)
        }
        Button("Open in Terminal", systemImage: "terminal") {
            onAction(.openInTerminal, folderURL)
        }
        Button("Show View Options", systemImage: "slider.horizontal.3") {
            onAction(.showViewOptions, folderURL)
        }
        Divider()
        Button("New Text File", systemImage: "doc.text") {
            onAction(.newTextFile, folderURL)
        }
    }
}

struct FolderColorMenu: View {
    let url: URL

    var body: some View {
        Menu {
            ForEach(FolderColor.allCases) { color in
                Button {
                    FolderColorStore.shared.set(color, for: url)
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(color.swatch).frame(width: 9, height: 9)
                        Text(color.title)
                        if FolderColorStore.shared.color(for: url) == color {
                            Spacer()
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Button("Clear Color", systemImage: "xmark.circle") {
                FolderColorStore.shared.set(nil, for: url)
            }
            .disabled(FolderColorStore.shared.color(for: url) == nil)
        } label: {
            Label("Folder Color", systemImage: "paintpalette")
        }
    }
}
