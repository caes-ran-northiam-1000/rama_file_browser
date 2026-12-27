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
        Section("Open") {
            Button("Open", systemImage: "arrow.up.right.square") {
                onAction(item, .open)
            }
            if let onQuickLook {
                Button("Quick Look", systemImage: "eye") {
                    onQuickLook(item)
                }
            }
            Button("Reveal in Finder", systemImage: "folder") {
                onAction(item, .reveal)
            }
        }

        Section("Pin") {
            Button(isPinned ? "Unpin" : "Pin Me", systemImage: isPinned ? "pin.slash" : "pin") {
                onAction(item, isPinned ? .unpin : .pin)
            }
        }

        if item.isDirectory {
            Section("Folder") {
                FolderColorMenu(url: item.url)
                Button("Open in New Tab", systemImage: "plus.square.on.square") {
                    onAction(item, .openInNewTab)
                }
                Button("Open in New Window", systemImage: "macwindow") {
                    openWindow(value: FolderWindow(url: item.url))
                }
                Button("Open in New Terminal", systemImage: "terminal") {
                    onAction(item, .openInTerminal)
                }
                Button("Add to Favorites", systemImage: "star") {
                    onAction(item, .addToFavorites)
                }
                Button("Paste Item Here", systemImage: "doc.on.clipboard") {
                    onAction(item, .pasteIntoFolder)
                }
            }
        }

        Section("Organize") {
            Button("Rename…", systemImage: "pencil") { onAction(item, .rename) }
            Button("Duplicate", systemImage: "plus.square.on.square") { onAction(item, .duplicate) }
            Button("Compress", systemImage: "archivebox") { onAction(item, .compress) }
            Button("Move to Bin", systemImage: "trash", role: .destructive) {
                onAction(item, .moveToBin)
            }
        }

        Section("Share & Paths") {
            ShareLink(item: item.url) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            Button("Copy", systemImage: "doc.on.doc") { onAction(item, .copy) }
            Button("Copy Path", systemImage: "link") { onAction(item, .copyPath) }
            Menu("Finder Tags", systemImage: "tag") {
                ForEach(FinderTagService.standardTags, id: \.self) { tagName in
                    Button {
                        onAction(item, .toggleFinderTag(tagName))
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(nsColor: FinderTagService.color(for: tagName)))
                                .frame(width: 9, height: 9)
                            Text(tagName)
                            if item.finderTags.contains(where: {
                                $0.caseInsensitiveCompare(tagName) == .orderedSame
                            }) {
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
            }
        }

        Section("More") {
            Button("Get Info", systemImage: "info.circle") { onAction(item, .getInfo) }
            Button("Quick Actions", systemImage: "bolt") { onAction(item, .quickActions) }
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
        Section("Create") {
            Button("New Folder…", systemImage: "folder.badge.plus") {
                onAction(.newFolder, folderURL)
            }
            Button("New File…", systemImage: "doc.badge.plus") {
                onAction(.newFile, folderURL)
            }
            Button("New Text File", systemImage: "doc.text") {
                onAction(.newTextFile, folderURL)
            }
        }
        Section("Clipboard") {
            Button("Paste", systemImage: "doc.on.clipboard") {
                onAction(.paste, folderURL)
            }
            .disabled(!canPasteFiles)
        }
        Section("Folder") {
            Button("Get Info", systemImage: "info.circle") {
                onAction(.getInfo, folderURL)
            }
            Button("Open in Terminal", systemImage: "terminal") {
                onAction(.openInTerminal, folderURL)
            }
        }
        Section("View") {
            Button("Show View Options", systemImage: "slider.horizontal.3") {
                onAction(.showViewOptions, folderURL)
            }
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
