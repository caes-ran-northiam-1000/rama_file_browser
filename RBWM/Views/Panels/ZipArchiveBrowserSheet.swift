import AppKit
import SwiftUI

struct ZipArchiveBrowserSheet: View {
    let archiveURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var listing: ZipArchiveListing?
    @State private var errorMessage: String?
    @State private var extractionMessage: String?
    @State private var destinationName: String
    @State private var isLoading = true
    @State private var isExtracting = false
    @State private var extractionTask: Task<Void, Never>?
    private let service = SafeZipArchiveService()

    init(archiveURL: URL) {
        self.archiveURL = archiveURL
        _destinationName = State(initialValue: archiveURL.deletingPathExtension().lastPathComponent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(archiveURL.lastPathComponent).rbwmFont(size: 17, weight: .semibold)
                    Text("ZIP archive · validated inspection").rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let listing {
                HStack(spacing: 12) {
                    Label("\(listing.entries.count.formatted()) entries", systemImage: "doc.zipper")
                    Label(ByteFormat.string(from: Int64(min(listing.uncompressedBytes, UInt64(Int64.max)))), systemImage: "internaldrive")
                    Spacer()
                }
                .rbwmFont(size: 12)
            }
            Divider()
            if let errorMessage {
                ContentUnavailableView("Archive could not be inspected", systemImage: "archivebox", description: Text(errorMessage))
            } else if isLoading {
                ProgressView("Reading archive directory…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let listing {
                List(listing.entries, id: \.path) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.isDirectory ? "folder" : entry.isSymbolicLink ? "link" : "doc")
                            .foregroundStyle(Color.textSecondary).frame(width: 18)
                        Text(entry.path).font(.system(size: 11, design: .monospaced))
                            .lineLimit(1).textSelection(.enabled)
                        Spacer(minLength: 4)
                        Text(entry.isDirectory ? "Folder" : ByteFormat.string(from: Int64(min(entry.uncompressedSize, UInt64(Int64.max)))))
                            .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("zipArchive.entry.\(entry.path)")
                }
                .accessibilityIdentifier("zipArchive.entries")
            }
            if let extractionMessage {
                Text(extractionMessage).rbwmFont(size: 12).foregroundStyle(Color.textSecondary).textSelection(.enabled)
            }
            HStack {
                TextField("New folder name", text: $destinationName).textFieldStyle(.roundedBorder).rbwmTextInputShortcutScope()
                Button {
                    chooseDestinationAndExtract()
                } label: {
                    if isExtracting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Extract to…", systemImage: "arrow.down.doc")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(listing == nil || isExtracting || destinationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("zipArchive.extract")
            }
            Text("Extraction always uses a new folder. Traversal paths, links, collisions and oversized entries are rejected.")
                .rbwmFont(size: 11).foregroundStyle(Color.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(minWidth: 620, idealWidth: 880, maxWidth: 1_300, minHeight: 460, idealHeight: 680, maxHeight: 1_000)
        .task(id: archiveURL.standardizedFileURL.path) {
            do {
                listing = try await service.list(archiveURL)
                errorMessage = nil
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
        .onDisappear { extractionTask?.cancel() }
    }

    private func chooseDestinationAndExtract() {
        let panel = NSOpenPanel()
        panel.title = "Choose Extraction Parent Folder"
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let name = destinationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            extractionMessage = "Enter a simple folder name without path separators."
            return
        }
        let destination = parent.appendingPathComponent(name, isDirectory: true)
        extractionTask?.cancel()
        isExtracting = true
        extractionMessage = nil
        extractionTask = Task {
            defer { isExtracting = false }
            do {
                let result = try await service.extract(archiveURL, to: destination)
                extractionMessage = "Extracted to \(result.path)"
                NSWorkspace.shared.activateFileViewerSelecting([result])
            } catch is CancellationError {
                extractionMessage = "Extraction cancelled. Temporary staging data was removed."
            } catch {
                extractionMessage = error.localizedDescription
            }
        }
    }
}
