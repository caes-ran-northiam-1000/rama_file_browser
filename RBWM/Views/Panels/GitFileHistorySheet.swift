import SwiftUI

struct GitFileHistorySheet: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var commits: [GitCommit] = []
    @State private var blame: [GitBlameLine] = []
    @State private var errorMessage: String?
    @State private var isLoading = true
    private let git = GitService()
    private let historyService = GitFileHistoryService()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(fileURL.lastPathComponent).font(.headline)
                    Text(fileURL.path).font(.caption2).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if let errorMessage {
                ContentUnavailableView("Git file history unavailable", systemImage: "clock", description: Text(errorMessage))
            } else if isLoading {
                ProgressView("Loading history and line attribution…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TabView {
                    List(commits) { commit in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(commit.subject).font(.callout.weight(.medium)).lineLimit(2)
                            HStack {
                                Text(commit.authorName)
                                Spacer()
                                Text(commit.authoredAt).lineLimit(1)
                                Text(commit.shortHash).monospaced()
                            }
                            .font(.caption2).foregroundStyle(Color.textSecondary)
                            if !commit.body.isEmpty {
                                Text(commit.body).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(3)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .tabItem { Label("History", systemImage: "clock") }
                    .accessibilityIdentifier("git.fileHistory.commits")

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(blame) { line in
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
                                        .font(.caption2).foregroundStyle(Color.textSecondary)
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
                        }
                        .padding(.vertical, 6)
                    }
                    .tabItem { Label("Blame", systemImage: "text.alignleft") }
                    .accessibilityIdentifier("git.fileHistory.blame")
                }
            }
        }
        .padding(14)
        .frame(minWidth: 640, idealWidth: 900, maxWidth: 1_300, minHeight: 460, idealHeight: 680, maxHeight: 1_000)
        .task(id: fileURL.standardizedFileURL.path) { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        commits = []
        blame = []
        defer { isLoading = false }
        do {
            guard let status = try await git.status(for: fileURL.deletingLastPathComponent()) else {
                throw GitFileHistoryError.invalidPath
            }
            let rootPath = status.root.standardizedFileURL.path
            let absolutePath = fileURL.standardizedFileURL.path
            guard absolutePath.hasPrefix(rootPath + "/") else { throw GitFileHistoryError.invalidPath }
            let relativePath = String(absolutePath.dropFirst(rootPath.count + 1))
            async let history = historyService.history(for: relativePath, in: status.root, limit: 100)
            async let lines = historyService.blame(for: relativePath, in: status.root)
            commits = try await history
            blame = try await lines
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
