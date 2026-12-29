import SwiftUI

struct GitFileHistorySheet: View {
    let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @State private var commits: [GitCommit] = []
    @State private var blame: [GitBlameLine] = []
    @State private var repositoryRoot: URL?
    @State private var relativePath: String?
    @State private var errorMessage: String?
    @State private var isLoading = true
    @State private var loadingHistory = false
    @State private var loadingBlame = false
    @State private var hasMoreHistory = false
    @State private var hasMoreBlame = false
    @State private var blameNextLine = 1

    private let historyPageSize = 50
    private let blamePageSize = 200
    private let git = GitService()
    private let historyService = GitFileHistoryService()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            content
        }
        .padding(14)
        .frame(minWidth: 640, idealWidth: 900, maxWidth: 1_300, minHeight: 460, idealHeight: 680, maxHeight: 1_000)
        .task(id: fileURL.standardizedFileURL.path) { await loadInitialPages() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(fileURL.lastPathComponent).rbwmFont(size: 17, weight: .semibold)
                Text(fileURL.path).rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let errorMessage {
            ContentUnavailableView("Git file history unavailable", systemImage: "clock", description: Text(errorMessage))
        } else if isLoading {
            ProgressView("Loading history and line attribution…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TabView {
                historyPage.tabItem { Label("History", systemImage: "clock") }
                blamePage.tabItem { Label("Blame", systemImage: "text.alignleft") }
            }
        }
    }

    private var historyPage: some View {
        VStack(spacing: 0) {
            List(commits) { commit in
                VStack(alignment: .leading, spacing: 4) {
                    Text(commit.subject).rbwmFont(size: 14, weight: .medium).lineLimit(2)
                    HStack {
                        Text(commit.authorName)
                        Spacer()
                        Text(commit.authoredAt).lineLimit(1)
                        Text(commit.shortHash).monospaced()
                    }
                    .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                    if !commit.body.isEmpty {
                        Text(commit.body).rbwmFont(size: 12).foregroundStyle(Color.textSecondary).lineLimit(3)
                    }
                }
                .padding(.vertical, 3)
            }
            .accessibilityIdentifier("git.fileHistory.commits")
            loadMoreButton(
                title: "Load more history",
                identifier: "git.fileHistory.loadMore",
                isLoading: loadingHistory,
                isAvailable: hasMoreHistory
            ) {
                await loadMoreHistory()
            }
        }
    }

    private var blamePage: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(blame) { line in
                        blameRow(line)
                    }
                }
                .padding(.vertical, 6)
            }
            .accessibilityIdentifier("git.fileHistory.blame")
            loadMoreButton(
                title: "Load next 200 lines",
                identifier: "git.fileHistory.loadMoreBlame",
                isLoading: loadingBlame,
                isAvailable: hasMoreBlame
            ) {
                await loadMoreBlame()
            }
        }
    }

    private func blameRow(_ line: GitBlameLine) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(String(line.finalLine))
                .frame(width: 42, alignment: .trailing)
                .foregroundStyle(Color.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(line.author).fontWeight(.medium)
                    Text(String(line.commitHash.prefix(9))).monospaced()
                    Spacer()
                    if let date = line.authoredAt {
                        Text(date.formatted(date: .numeric, time: .omitted))
                    }
                }
                .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                Text(line.content.isEmpty ? " " : line.content)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("git.fileHistory.blame.\(line.finalLine)")
    }

    private func loadMoreButton(
        title: String,
        identifier: String,
        isLoading: Bool,
        isAvailable: Bool,
        action: @escaping () async -> Void
    ) -> some View {
        Group {
            if isAvailable || isLoading {
                Button {
                    Task { await action() }
                } label: {
                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(title)
                    }
                }
                .disabled(isLoading)
                .padding(.vertical, 6)
                .accessibilityIdentifier(identifier)
            }
        }
    }

    private func loadInitialPages() async {
        isLoading = true
        errorMessage = nil
        commits = []
        blame = []
        hasMoreHistory = false
        hasMoreBlame = false
        blameNextLine = 1
        defer { isLoading = false }

        do {
            guard let status = try await git.status(for: fileURL.deletingLastPathComponent()) else {
                throw GitFileHistoryError.invalidPath
            }
            let rootPath = status.root.standardizedFileURL.path
            let absolutePath = fileURL.standardizedFileURL.path
            guard absolutePath.hasPrefix(rootPath + "/") else {
                throw GitFileHistoryError.invalidPath
            }
            let path = String(absolutePath.dropFirst(rootPath.count + 1))
            repositoryRoot = status.root
            relativePath = path

            async let initialHistory = historyService.history(
                for: path, in: status.root, limit: historyPageSize, skip: 0
            )
            async let initialBlame = historyService.blame(
                for: path, lineRange: 1...blamePageSize, in: status.root
            )
            let loadedHistory = try await initialHistory
            let loadedBlame = try await initialBlame
            commits = loadedHistory
            blame = loadedBlame
            hasMoreHistory = loadedHistory.count == historyPageSize
            hasMoreBlame = loadedBlame.count == blamePageSize
            blameNextLine = (loadedBlame.last?.finalLine ?? 0) + 1
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMoreHistory() async {
        guard !loadingHistory, hasMoreHistory,
              let repositoryRoot, let relativePath else { return }
        loadingHistory = true
        defer { loadingHistory = false }
        do {
            let page = try await historyService.history(
                for: relativePath, in: repositoryRoot, limit: historyPageSize, skip: commits.count
            )
            commits.append(contentsOf: page)
            hasMoreHistory = page.count == historyPageSize
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMoreBlame() async {
        guard !loadingBlame, hasMoreBlame,
              let repositoryRoot, let relativePath else { return }
        loadingBlame = true
        defer { loadingBlame = false }
        let first = blameNextLine
        let last = first + blamePageSize - 1
        do {
            let page = try await historyService.blame(
                for: relativePath, lineRange: first...last, in: repositoryRoot
            )
            blame.append(contentsOf: page)
            blameNextLine = (page.last?.finalLine ?? last) + 1
            hasMoreBlame = page.count == blamePageSize
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
