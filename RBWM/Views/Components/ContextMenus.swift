import AppKit
import SwiftUI

struct FileItemContextMenu: View {
    let item: FileItem
    let onAction: (FileItem, FileItemAction) -> Void

    var body: some View {
        if item.isDirectory {
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                onAction(item, .openInNewTab)
            }
            Button("Paste Item", systemImage: "doc.on.clipboard") {
                onAction(item, .pasteIntoFolder)
            }
            Divider()
        }
        Button("Open") { onAction(item, .open) }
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
        Menu("Add Finder Tag") {
            ForEach(TagColor.allCases, id: \.self) { color in
                Button {
                    onAction(item, .addTag(color))
                } label: {
                    Label {
                        Text(TagService.finderName(for: color))
                    } icon: {
                        Circle().fill(color.swatch).frame(width: 10, height: 10)
                    }
                }
            }
        }
        Divider()
        Button("Star") { onAction(item, .star) }
        Button("Remove Star") { onAction(item, .unstar) }
        if item.isDirectory {
            Button("Pin to Sidebar") { onAction(item, .pin) }
            Button("Unpin from Sidebar") { onAction(item, .unpin) }
        }
        Button("Quick Actions", systemImage: "bolt") { onAction(item, .quickActions) }
        Button("Reveal in Finder") { onAction(item, .reveal) }
        Button("Copy Path") { onAction(item, .copyPath) }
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
