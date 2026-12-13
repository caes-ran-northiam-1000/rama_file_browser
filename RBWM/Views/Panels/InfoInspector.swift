import AppKit
import SwiftUI

/// Metadata inspector for the selected filesystem item.
struct InfoInspector: View {
    let item: FileItem?
    let folderURL: URL?
    var onToggleTag: (URL, TagColor, Bool) -> Void = { _, _, _ in }

    @State private var metadata: FileMetadata?
    @State private var metadataError: String?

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
                    if let metadata {
                        Divider()
                        metadataSection(metadata)
                    } else if let metadataError {
                        Text(metadataError).font(.caption).foregroundStyle(.red)
                    } else {
                        ProgressView("Loading metadata…").font(.caption)
                    }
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
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("inspector.details")
        }
        .task(id: inspectedURL) {
            guard let inspectedURL else {
                metadata = nil
                metadataError = nil
                return
            }
            do {
                metadata = try await FileMetadataService().metadata(for: inspectedURL)
                metadataError = nil
            } catch {
                metadata = nil
                metadataError = error.localizedDescription
            }
        }
    }

    private func metadataSection(_ value: FileMetadata) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("More Information")
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("inspector.metadata.heading")
            metadataRow("Created", value: value.createdAt?.formatted(date: .long, time: .shortened) ?? "Unknown")
            metadataRow("Accessed", value: value.accessedAt?.formatted(date: .long, time: .shortened) ?? "Unknown")
            metadataRow("Allocated", value: value.allocatedSize.map { ByteFormat.string(from: $0) } ?? "Unknown")
            metadataRow("Kind / UTI", value: [value.kind, value.typeIdentifier].compactMap { $0 }.joined(separator: " · "))
            metadataRow("Owner / Group", value: [value.owner, value.group].compactMap { $0 }.joined(separator: " / "))
            metadataRow("Permissions", value: value.permissions ?? "Unknown")
            metadataRow("Volume", value: value.volumeName ?? "Unknown")
            metadataRow("Inode / Links", value: [
                value.inode.map(String.init),
                value.linkCount.map(String.init)
            ].compactMap { $0 }.joined(separator: " / "))
            metadataRow("Access", value: [
                value.isReadable ? "Read" : nil,
                value.isWritable ? "Write" : nil,
                value.isExecutable ? "Execute" : nil
            ].compactMap { $0 }.joined(separator: ", "))
            if value.isSymbolicLink, let destination = value.symbolicLinkDestination {
                metadataRow("Link Target", value: destination)
            }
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
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inspector.row.\(title.replacingOccurrences(of: " ", with: "-").lowercased())")
    }
}

#if DEBUG
#Preview {
    InfoInspector(item: PreviewFixtures.fileItems[0], folderURL: nil)
}
#endif
