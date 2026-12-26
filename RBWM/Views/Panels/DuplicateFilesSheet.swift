import AppKit
import SwiftUI

struct DuplicateFilesSheet: View {
    let rootURL: URL

    @Environment(\.dismiss) private var dismiss
    @State private var result: DuplicateScanResult?
    @State private var progress: DuplicateScanProgress?
    @State private var errorMessage: String?
    @State private var isScanning = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Duplicate Files").font(.title2.weight(.semibold))
                    Text(rootURL.path)
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Close", action: { dismiss() })
                    .keyboardShortcut(.cancelAction)
            }
            if isScanning {
                ProgressView(value: progressFraction)
                if let progress {
                    Text(
                        "\(progress.examinedFiles.formatted()) files examined · " +
                        "\(progress.hashedFiles.formatted()) hashed · " +
                        "\(ByteFormat.string(from: progress.bytesRead)) read"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                } else {
                    Text("Indexing files and grouping matching sizes…")
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            if let errorMessage {
                ContentUnavailableView(
                    "Duplicate scan failed",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
            } else if let result {
                HStack(spacing: 14) {
                    summary("Groups", value: result.groups.count.formatted())
                    summary("Duplicate files", value: result.duplicateFileCount.formatted())
                    summary("Duplicate logical bytes", value: ByteFormat.string(from: result.duplicateLogicalBytes))
                    Spacer(minLength: 0)
                }
                if result.wasTruncated {
                    Label(
                        "The scan reached the 100,000-file safety limit. Results are partial.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                if result.unreadableFiles > 0 {
                    Text("\(result.unreadableFiles.formatted()) files could not be read or changed during scanning.")
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
                if result.groups.isEmpty {
                    ContentUnavailableView(
                        "No exact duplicates found",
                        systemImage: "doc.on.doc",
                        description: Text("Files are compared by size and SHA-256 content, not by name.")
                    )
                } else {
                    List {
                        ForEach(result.groups) { group in
                            Section {
                                ForEach(group.files) { file in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.name).font(.callout.weight(.medium)).lineLimit(1)
                                            Text(file.url.deletingLastPathComponent().path)
                                                .font(.caption2)
                                                .foregroundStyle(Color.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Text(ByteFormat.string(from: file.size))
                                            .font(.caption.monospacedDigit())
                                        Button("Reveal") {
                                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    .padding(.vertical, 2)
                                }
                            } header: {
                                HStack {
                                    Text("\(group.files.count) identical files")
                                    Spacer()
                                    Text("\(ByteFormat.string(from: group.sizePerFile)) each")
                                    Text("· \(ByteFormat.string(from: group.duplicateLogicalBytes)) additional logical bytes")
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text("Exact content matches only. Symlinks and hard links are excluded; no files are changed.")
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if !isScanning {
                    Button("Scan Again") { Task { await scan() } }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 700, minHeight: 520)
        .task(id: rootURL.standardizedFileURL.path) {
            await scan()
        }
    }

    private var progressFraction: Double? {
        guard let progress, progress.hashCandidates > 0 else { return nil }
        return min(1, Double(progress.hashedFiles) / Double(progress.hashCandidates))
    }

    private func summary(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Color.textSecondary)
            Text(value).font(.headline.monospacedDigit())
        }
    }

    @MainActor
    private func scan() async {
        result = nil
        errorMessage = nil
        progress = nil
        isScanning = true
        defer { isScanning = false }
        do {
            result = try await DuplicateFileService().scan(rootURL) { progress = $0 }
        } catch is CancellationError {
            // Closing the sheet cancels the traversal or current streaming hash.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
