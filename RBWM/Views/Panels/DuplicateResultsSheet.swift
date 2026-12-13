import AppKit
import SwiftUI

struct DuplicateResultsSheet: View {
    let root: URL
    let result: DuplicateScanResult

    @Environment(\.dismiss) private var dismiss

    private var duplicateFileCount: Int {
        result.groups.reduce(0) { $0 + $1.urls.count }
    }

    private var reclaimableBytes: Int64 {
        result.groups.reduce(Int64(0)) { total, group in
            let (groupBytes, multiplicationOverflow) = group.size.multipliedReportingOverflow(
                by: Int64(max(0, group.urls.count - 1))
            )
            guard !multiplicationOverflow else { return Int64.max }
            let (combined, additionOverflow) = total.addingReportingOverflow(groupBytes)
            return additionOverflow ? Int64.max : combined
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Duplicate Files").font(.title2.weight(.semibold))
                Text(root.path)
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            HStack(spacing: 16) {
                summaryMetric("Groups", value: result.groups.count)
                summaryMetric("Files", value: duplicateFileCount)
                summaryMetric("Potential savings", value: ByteFormat.string(from: reclaimableBytes))
            }
            .accessibilityElement(children: .combine)
            Divider()
            if result.groups.isEmpty {
                EmptyStateView(
                    title: "No duplicates found",
                    message: "The scan checked \(result.scannedFileCount) regular files. No byte-identical file groups were found."
                )
            } else {
                List(result.groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(ByteFormat.string(from: group.size))
                                .font(.caption.weight(.semibold))
                            Text("\(group.urls.count) identical files")
                                .font(.caption)
                                .foregroundStyle(Color.textSecondary)
                            Spacer()
                            Button("Reveal") {
                                NSWorkspace.shared.activateFileViewerSelecting(group.urls)
                            }
                            .buttonStyle(.borderless)
                        }
                        ForEach(group.urls, id: \.path) { url in
                            HStack(spacing: 8) {
                                Image(systemName: "doc")
                                    .foregroundStyle(Color.textSecondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent).font(.callout).lineLimit(1)
                                    Text(url.deletingLastPathComponent().path)
                                        .font(.caption2)
                                        .foregroundStyle(Color.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.path, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Copy path for \(url.lastPathComponent)")
                            }
                        }
                        Text("SHA-256: \(group.sha256)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(Color.textSecondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 6)
                }
                .listStyle(.inset)
            }
            HStack {
                Text("Scanned \(result.scannedFileCount) files · hashed \(result.hashedFileCount) same-size candidates")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                Button("Done", action: { dismiss() })
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 700, minHeight: 540)
        .accessibilityIdentifier("duplicate.results")
    }

    private func summaryMetric(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Color.textSecondary)
            Text(value, format: .number).font(.headline.monospacedDigit())
        }
    }

    private func summaryMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Color.textSecondary)
            Text(value).font(.headline.monospacedDigit())
        }
    }
}
