import AppKit
import SwiftUI

/// Metadata inspector for the selected filesystem item.
struct InfoInspector: View {
    let item: FileItem?
    let folderURL: URL?
    var onToggleTag: (URL, TagColor, Bool) -> Void = { _, _, _ in }

    private var inspectedURL: URL? { item?.url ?? folderURL }
    private var displayedName: String { item?.name ?? folderURL?.lastPathComponent ?? "Get Info" }
    private var displayedTags: [String] { item?.tagNames ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    if let item {
                        ThumbnailView(item: item, size: 44)
                        Text(displayedName).font(.headline).lineLimit(2).textSelection(.enabled)
                    } else if folderURL != nil {
                        FileGlyph(glyph: FileGlyphMapping.folder, size: 36)
                        Text(displayedName).font(.headline).lineLimit(2).textSelection(.enabled)
                    } else {
                        Image(systemName: "info.circle").font(.title2)
                        Text("Get Info").font(.headline)
                    }
                }
                Divider()
                if let inspectedURL {
                    tagPicker(for: inspectedURL)
                    Divider()
                    if let item {
                        metadataRow("Kind", value: item.isDirectory ? "Folder" : item.kind)
                        metadataRow("Size", value: item.isDirectory ? "—" : ByteFormat.string(from: item.size))
                        metadataRow("Modified", value: item.modified?.formatted(date: .long, time: .shortened) ?? "Unknown")
                    } else {
                        metadataRow("Kind", value: "Folder")
                    }
                    metadataRow("Location", value: inspectedURL.deletingLastPathComponent().path)
                    metadataRow("Path", value: inspectedURL.path)
                        .textSelection(.enabled)
                    HStack {
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([inspectedURL]) }
                        Button("Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(inspectedURL.path, forType: .string)
                        }
                    }
                    .buttonStyle(.bordered)
                } else {
                    Text("Select a file or folder to inspect its metadata.")
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tagPicker(for url: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tags").font(.caption).foregroundStyle(Color.textSecondary)
            ForEach(TagColor.allCases, id: \.self) { color in
                let name = TagService.finderName(for: color)
                let isApplied = displayedTags.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
                Button {
                    onToggleTag(url, color, isApplied)
                } label: {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(color.swatch)
                            .frame(width: 28, height: 28)
                            .overlay {
                                Circle().strokeBorder(isApplied ? Color.textPrimary : Color.clear, lineWidth: 2)
                            }
                        Text(name).foregroundStyle(Color.textPrimary)
                        Spacer(minLength: 0)
                        if isApplied {
                            Image(systemName: "checkmark").foregroundStyle(Color.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name) tag")
                .accessibilityValue(isApplied ? "Applied" : "Not applied")
                .help(isApplied ? "Remove \(name) tag" : "Add \(name) tag")
            }
        }
    }

    private func metadataRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Color.textSecondary)
            Text(value).font(.callout).lineLimit(3).textSelection(.enabled)
        }
    }
}

#if DEBUG
#Preview {
    InfoInspector(item: PreviewFixtures.fileItems[0], folderURL: nil)
}
#endif
