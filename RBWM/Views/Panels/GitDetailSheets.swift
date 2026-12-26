import AppKit
import SwiftUI

@MainActor
private enum GitDiffSheetSizing {
    static func preferredSize() -> CGSize {
        let visible = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.size
            ?? CGSize(width: 1280, height: 800)
        return CGSize(
            width: min(1_600, max(640, visible.width * 0.88)),
            height: min(1_100, max(440, visible.height * 0.86))
        )
    }

    static func minimumSize(around preferred: CGSize) -> CGSize {
        CGSize(width: min(640, preferred.width), height: min(420, preferred.height))
    }
}

struct GitFileDiffSheet: View {
    let entry: GitEntry
    let root: URL
    let gitOverridePath: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var diff: String?
    @State private var errorMessage: String?
    private let service = GitService()

    var body: some View {
        let preferred = GitDiffSheetSizing.preferredSize()
        let minimum = GitDiffSheetSizing.minimumSize(around: preferred)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(URL(fileURLWithPath: entry.path).lastPathComponent).font(.headline).lineLimit(1)
                    Text(entry.path).font(.caption).foregroundStyle(Color.textSecondary).textSelection(.enabled)
                }
                Spacer()
                Button("Open File") {
                    NSWorkspace.shared.open(root.appendingPathComponent(entry.path))
                }
                .help("Open the changed file in its default application")
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if let errorMessage {
                ContentUnavailableView("Diff unavailable", systemImage: "doc.text.magnifyingglass", description: Text(errorMessage))
            } else if let diff {
                if diff.isEmpty {
                    ContentUnavailableView("No unstaged diff", systemImage: "doc.text", description: Text("The file may have changed since the diff was requested."))
                } else {
                    GitHighlightedDiffView(diff: diff, filePath: entry.path, colorScheme: colorScheme)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            } else {
                ProgressView("Loading diff…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(minWidth: minimum.width, idealWidth: preferred.width, maxWidth: preferred.width,
               minHeight: minimum.height, idealHeight: preferred.height, maxHeight: preferred.height)
        .task(id: entry.id) {
            diff = nil
            errorMessage = nil
            do {
                diff = try await service.unstagedDiff(for: entry, in: root, overridePath: gitOverridePath)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct GitCommitDetailsSheet: View {
    let commit: GitCommit
    let root: URL
    let gitOverridePath: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var details: String?
    @State private var errorMessage: String?
    private let service = GitService()

    var body: some View {
        let preferred = GitDiffSheetSizing.preferredSize()
        let minimum = GitDiffSheetSizing.minimumSize(around: preferred)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(commit.subject).font(.headline).textSelection(.enabled)
                    Text("\(commit.authorName) <\(commit.authorEmail)>")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                    Text("\(commit.authoredAt) · \(commit.shortHash)")
                        .font(.caption2).foregroundStyle(Color.textSecondary).textSelection(.enabled)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !commit.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(commit.body.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.callout).textSelection(.enabled)
            }
            Divider()
            if let errorMessage {
                ContentUnavailableView("Commit details unavailable", systemImage: "clock", description: Text(errorMessage))
            } else if let details {
                GitHighlightedDiffView(diff: details, filePath: nil, colorScheme: colorScheme)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                ProgressView("Loading commit details…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(minWidth: minimum.width, idealWidth: preferred.width, maxWidth: preferred.width,
               minHeight: minimum.height, idealHeight: preferred.height, maxHeight: preferred.height)
        .task(id: commit.id) {
            details = nil
            errorMessage = nil
            do {
                details = try await service.commitDetails(commit, in: root, overridePath: gitOverridePath)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
