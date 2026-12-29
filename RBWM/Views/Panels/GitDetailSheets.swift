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
    let entries: [GitEntry]
    let initialScope: GitDiffScope
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var diff: String?
    @State private var errorMessage: String?
    @State private var currentEntry: GitEntry
    @State private var diffScope: GitDiffScope
    @State private var isBusy = false
    @State private var actionMessage: String?
    @AppStorage("rbwm.git.diff.layout") private var diffLayoutRaw = GitDiffLayout.unified.rawValue
    private let service = GitService()

    init(entry: GitEntry, root: URL, gitOverridePath: String?, entries: [GitEntry] = [], initialScope: GitDiffScope = .unstaged) {
        self.entry = entry
        self.root = root
        self.gitOverridePath = gitOverridePath
        let resolvedEntries = entries.isEmpty ? [entry] : entries
        self.entries = resolvedEntries
        self.initialScope = initialScope
        _currentEntry = State(initialValue: entry)
        _diffScope = State(initialValue: initialScope)
    }

    private var diffLayout: GitDiffLayout {
        GitDiffLayout(rawValue: diffLayoutRaw) ?? .unified
    }

    private var currentIndex: Int {
        entries.firstIndex(of: currentEntry) ?? 0
    }

    private var diffStats: (additions: Int, deletions: Int) {
        var additions = 0
        var deletions = 0
        for line in diff?.components(separatedBy: .newlines) ?? [] {
            if line.hasPrefix("+") && !line.hasPrefix("+++ ") { additions += 1 }
            if line.hasPrefix("-") && !line.hasPrefix("--- ") { deletions += 1 }
        }
        return (additions, deletions)
    }

    var body: some View {
        let preferred = GitDiffSheetSizing.preferredSize()
        let minimum = GitDiffSheetSizing.minimumSize(around: preferred)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    NSWorkspace.shared.open(root.appendingPathComponent(currentEntry.path))
                } label: {
                    Image(systemName: "doc.text")
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.borderless)
                .help("Open File")

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(URL(fileURLWithPath: currentEntry.path).lastPathComponent)
                            .rbwmFont(size: 17, weight: .semibold)
                            .lineLimit(1)
                        if let diff, !diff.isEmpty {
                            Text("+\(diffStats.additions)")
                                .rbwmFont(size: 11, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(.green)
                            Text("-\(diffStats.deletions)")
                                .rbwmFont(size: 11, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(.red)
                        }
                    }
                    Text(currentEntry.path)
                        .rbwmFont(size: 12)
                        .foregroundStyle(Color.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                }
                Spacer()

                if entries.count > 1 {
                    HStack(spacing: 2) {
                        Button {
                            moveSelection(by: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(currentIndex == 0)
                        Text("\(currentIndex + 1) / \(entries.count)")
                            .rbwmFont(size: 12)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 48)
                        Button {
                            moveSelection(by: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(currentIndex == entries.count - 1)
                    }
                    .buttonStyle(.borderless)
                }

                Picker("Diff scope", selection: $diffScope) {
                    if currentEntry.worktree != nil || currentEntry.isUntracked {
                        Text(GitDiffScope.unstaged.title).tag(GitDiffScope.unstaged)
                    }
                    if currentEntry.index != nil {
                        Text(GitDiffScope.staged.title).tag(GitDiffScope.staged)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .accessibilityLabel("Diff scope")

                Picker("Diff layout", selection: $diffLayoutRaw) {
                    Text(GitDiffLayout.unified.title).tag(GitDiffLayout.unified.rawValue)
                    Text(GitDiffLayout.sideBySide.title).tag(GitDiffLayout.sideBySide.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
                .accessibilityLabel("Diff layout")

                Menu {
                    Button("Open File") {
                        NSWorkspace.shared.open(root.appendingPathComponent(currentEntry.path))
                    }
                    Button("Copy File Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(currentEntry.path, forType: .string)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("More diff actions")

                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .frame(height: 78)
            .background(Color.white)
            Rectangle()
                .fill(Color.black.opacity(0.08))
                .frame(height: 1)

            HStack(spacing: 8) {
                if diffScope == .unstaged && (currentEntry.worktree != nil || currentEntry.isUntracked) {
                    Button("Stage") {
                        performAction { try await service.stage(currentEntry.path, in: root, overridePath: gitOverridePath) }
                    }
                    .disabled(isBusy)
                }
                if diffScope == .staged && currentEntry.index != nil {
                    Button("Unstage") {
                        performAction { try await service.unstage(currentEntry.path, in: root, overridePath: gitOverridePath) }
                    }
                    .disabled(isBusy)
                }
                if diffScope == .unstaged && currentEntry.worktree != nil {
                    Button("Discard", role: .destructive) {
                        performAction { try await service.discardTrackedChanges(currentEntry.path, in: root, overridePath: gitOverridePath) }
                    }
                    .disabled(isBusy)
                }
                if let actionMessage {
                    Text(actionMessage)
                        .rbwmFont(size: 12)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(diffScope.title)
                    .rbwmFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .frame(height: 38)
            .background(Color.white)
            Rectangle()
                .fill(Color.black.opacity(0.06))
                .frame(height: 1)

            if let errorMessage {
                ContentUnavailableView("Diff unavailable", systemImage: "doc.text.magnifyingglass", description: Text(errorMessage))
            } else if let diff {
                if diff.isEmpty {
                    ContentUnavailableView("No \(diffScope.title.lowercased()) diff", systemImage: "doc.text", description: Text("The file may have changed since the diff was requested."))
                } else {
                    let assessment = GitDiffPolicy.assess(diff)
                    if let notice = assessment.notice {
                        ContentUnavailableView("Diff unavailable", systemImage: "doc.text.magnifyingglass", description: Text(notice))
                    } else if diffLayout == .sideBySide {
                        GitSideBySideDiffView(diff: diff)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        GitHighlightedDiffView(diff: diff, filePath: currentEntry.path, colorScheme: colorScheme)
                    }
                }
            } else {
                ProgressView("Loading diff…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.white)
        .foregroundStyle(Color.black.opacity(0.88))
        .preferredColorScheme(.light)
        .frame(minWidth: minimum.width, idealWidth: preferred.width, maxWidth: preferred.width,
               minHeight: minimum.height, idealHeight: preferred.height, maxHeight: preferred.height)
        .task(id: "\(currentEntry.id)|\(diffScope.rawValue)") {
            await loadDiff()
        }
    }

    private func moveSelection(by offset: Int) {
        let next = min(max(currentIndex + offset, 0), entries.count - 1)
        guard next != currentIndex else { return }
        currentEntry = entries[next]
        if diffScope == .staged && currentEntry.index == nil {
            diffScope = .unstaged
        } else if diffScope == .unstaged && currentEntry.worktree == nil && currentEntry.index != nil {
            diffScope = .staged
        }
    }

    private func loadDiff() async {
        diff = nil
        errorMessage = nil
        actionMessage = nil
        do {
            diff = diffScope == .staged
                ? try await service.stagedDiff(for: currentEntry, in: root, overridePath: gitOverridePath)
                : try await service.unstagedDiff(for: currentEntry, in: root, overridePath: gitOverridePath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performAction(_ operation: @escaping () async throws -> Void) {
        isBusy = true
        actionMessage = nil
        Task {
            do {
                try await operation()
                actionMessage = "Updated"
                if let status = try await service.status(for: root, overridePath: gitOverridePath) {
                    if let updated = status.entries.first(where: { $0.path == currentEntry.path }) {
                        currentEntry = updated
                    }
                }
                await loadDiff()
            } catch {
                actionMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

struct GitCommitDetailsSheet: View {
    let commit: GitCommit
    let root: URL
    let gitOverridePath: String?
    var isExternalViewer = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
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
                    Text(commit.subject).rbwmFont(size: 17, weight: .semibold).textSelection(.enabled)
                    Text("\(commit.authorName) <\(commit.authorEmail)>")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                    Text("\(commit.authoredAt) · \(commit.shortHash)")
                        .rbwmFont(size: 11).foregroundStyle(Color.textSecondary).textSelection(.enabled)
                }
                Spacer()
                if !isExternalViewer {
                    Button {
                        openWindow(value: GitCommitDiffWindow(
                            commit: commit,
                            root: root,
                            gitOverridePath: gitOverridePath
                        ))
                    } label: {
                        Label("Open in External Diff Viewer", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help("Open this commit diff in a separate window")
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !commit.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(commit.body.trimmingCharacters(in: .whitespacesAndNewlines))
                    .rbwmFont(size: 14).textSelection(.enabled)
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
    let scope: GitDiffScope
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow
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
                        .rbwmFont(size: 12, weight: .semibold)
                        .lineLimit(1)
                    Text("Inline diff")
                        .rbwmFont(size: 11)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    openWindow(value: GitDiffWindow(
                        entry: entry,
                        root: root,
                        entries: [entry],
                        scope: scope
                    ))
                } label: {
                    Label("Open in External Viewer", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
                .help("Open this file diff in a separate window")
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
        .task(id: "\(entry.id)|\(scope.rawValue)") {
            diff = nil
            errorMessage = nil
            do {
                diff = scope == .staged
                    ? try await service.stagedDiff(for: entry, in: root, overridePath: gitOverridePath)
                    : try await service.unstagedDiff(for: entry, in: root, overridePath: gitOverridePath)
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
    let leftNumber: Int?
    let rightNumber: Int?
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
        var removalNumbers: [Int] = []
        var additionNumbers: [Int] = []
        var oldLine = 1
        var newLine = 1

        func flushChanges() {
            let count = max(removals.count, additions.count)
            guard count > 0 else { return }
            for index in 0..<count {
                let left = index < removals.count ? removals[index] : ""
                let right = index < additions.count ? additions[index] : ""
                let leftNumber = index < removalNumbers.count ? removalNumbers[index] : nil
                let rightNumber = index < additionNumbers.count ? additionNumbers[index] : nil
                let kind: GitSideBySideRow.Kind
                if !left.isEmpty && !right.isEmpty {
                    kind = .changed
                } else if !left.isEmpty {
                    kind = .removed
                } else {
                    kind = .added
                }
                output.append(GitSideBySideRow(
                    id: output.count,
                    left: left,
                    right: right,
                    leftNumber: leftNumber,
                    rightNumber: rightNumber,
                    kind: kind
                ))
            }
            removals.removeAll(keepingCapacity: true)
            additions.removeAll(keepingCapacity: true)
            removalNumbers.removeAll(keepingCapacity: true)
            additionNumbers.removeAll(keepingCapacity: true)
        }

        for line in diff.components(separatedBy: .newlines) {
            if line.hasPrefix("diff --git") || line.hasPrefix("index ")
                || line.hasPrefix("--- ") || line.hasPrefix("+++ ") {
                continue
            }
            if line.hasPrefix("@@") {
                flushChanges()
                let ranges = line.matches(of: /[-+](\d+)/)
                if ranges.count >= 2 {
                    oldLine = Int(ranges[0].output.1) ?? oldLine
                    newLine = Int(ranges[1].output.1) ?? newLine
                }
                output.append(GitSideBySideRow(
                    id: output.count,
                    left: line,
                    right: line,
                    leftNumber: nil,
                    rightNumber: nil,
                    kind: .hunk
                ))
            } else if line.hasPrefix("-") {
                removals.append(String(line.dropFirst()))
                removalNumbers.append(oldLine)
                oldLine += 1
            } else if line.hasPrefix("+") {
                additions.append(String(line.dropFirst()))
                additionNumbers.append(newLine)
                newLine += 1
            } else if line.hasPrefix(" ") {
                flushChanges()
                let value = String(line.dropFirst())
                output.append(GitSideBySideRow(
                    id: output.count,
                    left: value,
                    right: value,
                    leftNumber: oldLine,
                    rightNumber: newLine,
                    kind: .context
                ))
                oldLine += 1
                newLine += 1
            } else if !line.isEmpty && !line.hasPrefix("\\ No newline") {
                flushChanges()
                output.append(GitSideBySideRow(
                    id: output.count,
                    left: line,
                    right: line,
                    leftNumber: nil,
                    rightNumber: nil,
                    kind: .hunk
                ))
            }
        }
        flushChanges()
        return output
    }

    var body: some View {
        GeometryReader { geometry in
            let contentWidth = max(720, geometry.size.width)
            let firstHunk = rows.first(where: { $0.kind == .hunk })
            VStack(spacing: 0) {
                if let firstHunk {
                    hunkHeader(firstHunk.left)
                        .frame(width: contentWidth)
                    Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
                }

                HStack(spacing: 0) {
                    columnHeader("Before", isBefore: true)
                    Rectangle().fill(Color.black.opacity(0.09)).frame(width: 1)
                    columnHeader("After", isBefore: false)
                }
                .frame(width: contentWidth, height: 44)
                .background(Color.white)
                Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)

                if rows.isEmpty {
                    ContentUnavailableView(
                        "No comparable lines",
                        systemImage: "arrow.left.arrow.right",
                        description: Text("This change does not contain text hunks to compare.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(spacing: 0) {
                            ForEach(rows.filter { $0.id != firstHunk?.id }) { row in
                                if row.kind == .hunk {
                                    hunkHeader(row.left)
                                        .frame(width: contentWidth)
                                } else {
                                    HStack(alignment: .top, spacing: 0) {
                                        side(row.left, number: row.leftNumber, kind: row.kind, isLeft: true)
                                            .frame(width: contentWidth / 2)
                                        Rectangle().fill(Color.black.opacity(0.07)).frame(width: 1)
                                        side(row.right, number: row.rightNumber, kind: row.kind, isLeft: false)
                                            .frame(width: contentWidth / 2 - 1)
                                    }
                                    .frame(width: contentWidth)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(Color.black.opacity(0.035)).frame(height: 1)
                                    }
                                }
                            }
                        }
                    }
                    .contentMargins(.horizontal, 0, for: .scrollContent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .background(Color.white)
        .foregroundStyle(Color.black.opacity(0.88))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func hunkHeader(_ title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(Color.themeAccent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.blue.opacity(0.055))
    }

    private func columnHeader(_ title: String, isBefore: Bool) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isBefore ? Color.red.opacity(0.75) : Color.green.opacity(0.75))
                .frame(width: 8, height: 8)
            Text(title)
                .rbwmFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.black.opacity(0.76))
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func side(_ value: String, number: Int?, kind: GitSideBySideRow.Kind, isLeft: Bool) -> some View {
        let tint: Color = {
            switch kind {
            case .removed: Color.red.opacity(isLeft ? 0.09 : 0.025)
            case .added: Color.green.opacity(isLeft ? 0.025 : 0.09)
            case .changed: (isLeft ? Color.red : Color.green).opacity(0.075)
            case .context, .hunk: Color.clear
            }
        }()
        HStack(alignment: .top, spacing: 0) {
            Text(number.map(String.init) ?? "")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color.black.opacity(0.38))
                .frame(width: 50, alignment: .trailing)
                .padding(.trailing, 9)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.018))

            Text(value.isEmpty ? "·" : value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(value.isEmpty ? Color.black.opacity(0.2) : Color.black.opacity(0.88))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
        }
        .frame(maxWidth: .infinity)
        .background(tint)
    }
}
