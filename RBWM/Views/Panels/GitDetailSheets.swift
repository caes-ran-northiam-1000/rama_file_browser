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
    @AppStorage("rbwm.git.diff.layout") private var diffLayoutRaw = GitDiffLayout.unified.rawValue
    private let service = GitService()

    private var diffLayout: GitDiffLayout {
        GitDiffLayout(rawValue: diffLayoutRaw) ?? .unified
    }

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
                Picker("Diff layout", selection: $diffLayoutRaw) {
                    Text(GitDiffLayout.unified.title).tag(GitDiffLayout.unified.rawValue)
                    Text(GitDiffLayout.sideBySide.title).tag(GitDiffLayout.sideBySide.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
                .accessibilityLabel("Diff layout")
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
                    let assessment = GitDiffPolicy.assess(diff)
                    if let notice = assessment.notice {
                        ContentUnavailableView("Diff unavailable", systemImage: "doc.text.magnifyingglass", description: Text(notice))
                    } else if diffLayout == .sideBySide {
                        GitSideBySideDiffView(diff: diff)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        GitHighlightedDiffView(diff: diff, filePath: entry.path, colorScheme: colorScheme)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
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

/// Compact embedded diff used when the Git viewer is configured for inline presentation.
struct GitInlineDiffPanel: View {
    let entry: GitEntry
    let root: URL
    let gitOverridePath: String?
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var diff: String?
    @State private var errorMessage: String?
    private let service = GitService()

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right")
                    .foregroundStyle(Color.themeAccent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(URL(fileURLWithPath: entry.path).lastPathComponent)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("Inline diff")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open File") {
                    NSWorkspace.shared.open(root.appendingPathComponent(entry.path))
                }
                .buttonStyle(.borderless)
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Close inline diff")
            }
            if let errorMessage {
                ContentUnavailableView("Diff unavailable", systemImage: "doc.text.magnifyingglass", description: Text(errorMessage))
            } else if let diff {
                if diff.isEmpty {
                    ContentUnavailableView("No unstaged diff", systemImage: "doc.text", description: Text("The file may have changed since the diff was requested."))
                } else {
                    GitHighlightedDiffView(diff: diff, filePath: entry.path, colorScheme: colorScheme)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
            } else {
                ProgressView("Loading diff…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(9)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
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

private struct GitSideBySideRow: Identifiable {
    enum Kind: Equatable {
        case context
        case removed
        case added
        case changed
        case hunk
    }

    let id: Int
    let left: String
    let right: String
    let kind: Kind
}

/// A two-column patch view. Consecutive deletion/addition runs are paired by row,
/// while context and hunk boundaries remain aligned on both sides.
struct GitSideBySideDiffView: View {
    let diff: String

    private var rows: [GitSideBySideRow] {
        var output: [GitSideBySideRow] = []
        var removals: [String] = []
        var additions: [String] = []

        func flushChanges() {
            let count = max(removals.count, additions.count)
            guard count > 0 else { return }
            for index in 0..<count {
                let left = index < removals.count ? removals[index] : ""
                let right = index < additions.count ? additions[index] : ""
                let kind: GitSideBySideRow.Kind
                if !left.isEmpty && !right.isEmpty {
                    kind = .changed
                } else if !left.isEmpty {
                    kind = .removed
                } else {
                    kind = .added
                }
                output.append(GitSideBySideRow(id: output.count, left: left, right: right, kind: kind))
            }
            removals.removeAll(keepingCapacity: true)
            additions.removeAll(keepingCapacity: true)
        }

        for line in diff.components(separatedBy: .newlines) {
            if line.hasPrefix("diff --git") || line.hasPrefix("index ")
                || line.hasPrefix("--- ") || line.hasPrefix("+++ ") {
                continue
            }
            if line.hasPrefix("@@") {
                flushChanges()
                output.append(GitSideBySideRow(id: output.count, left: line, right: line, kind: .hunk))
            } else if line.hasPrefix("-") {
                removals.append(String(line.dropFirst()))
            } else if line.hasPrefix("+") {
                additions.append(String(line.dropFirst()))
            } else if line.hasPrefix(" ") {
                flushChanges()
                let value = String(line.dropFirst())
                output.append(GitSideBySideRow(id: output.count, left: value, right: value, kind: .context))
            } else if !line.isEmpty && !line.hasPrefix("\\ No newline") {
                flushChanges()
                output.append(GitSideBySideRow(id: output.count, left: line, right: line, kind: .hunk))
            }
        }
        flushChanges()
        return output
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("BEFORE")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                Text("AFTER")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.045))

            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.kind == .hunk {
                            Text(row.left)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.themeAccent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.themeAccent.opacity(0.09))
                        } else {
                            HStack(alignment: .top, spacing: 0) {
                                side(row.left, kind: row.kind, isLeft: true)
                                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
                                side(row.right, kind: row.kind, isLeft: false)
                            }
                        }
                        Divider().opacity(0.35)
                    }
                }
            }
        }
        .background(Color.cardBackground)
    }

    @ViewBuilder
    private func side(_ value: String, kind: GitSideBySideRow.Kind, isLeft: Bool) -> some View {
        let tint: Color = {
            switch kind {
            case .removed: Color.red.opacity(isLeft ? 0.14 : 0.035)
            case .added: Color.green.opacity(isLeft ? 0.035 : 0.14)
            case .changed: (isLeft ? Color.red : Color.green).opacity(0.13)
            case .context, .hunk: Color.clear
            }
        }()
        Text(value.isEmpty ? " " : value)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint)
    }
}
