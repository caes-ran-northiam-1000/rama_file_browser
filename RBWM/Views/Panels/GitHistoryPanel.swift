import SwiftUI

struct GitHistoryPanel: View {
  let status: GitStatus
  let gitOverridePath: String?

  @State private var commits: [GitCommit] = []
  @State private var selectedCommit: GitCommit?
  @State private var isLoading = false
  @State private var isLoadingMore = false
  @State private var hasMore = false
  @State private var errorMessage: String?
  private let service = GitService()
  private let pageSize = 20

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Commits")
          .rbwmFont(size: 12, weight: .semibold)
          .foregroundStyle(Color.textSecondary)
        Spacer()
        Text("\(commits.count)")
          .rbwmFont(size: 11)
          .foregroundStyle(Color.textSecondary)
      }

      if isLoading && commits.isEmpty {
        ProgressView("Loading history…")
          .controlSize(.small)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if commits.isEmpty, let errorMessage {
        ContentUnavailableView(
          "History unavailable",
          systemImage: "clock",
          description: Text(errorMessage)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if commits.isEmpty {
        ContentUnavailableView(
          "No commits yet",
          systemImage: "clock",
          description: Text("Commits on the current branch will appear here.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(commits) { commit in
              Button {
                selectedCommit = commit
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Text(commit.subject)
                    .rbwmFont(size: 14, weight: .medium)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                  HStack(spacing: 4) {
                    Text(commit.shortHash)
                      .font(.system(.caption2, design: .monospaced))
                    Text("·")
                    Text(commit.authorName)
                      .lineLimit(1)
                    Spacer(minLength: 2)
                  }
                  .rbwmFont(size: 11)
                  .foregroundStyle(Color.textSecondary)
                  Text(commit.authoredAt)
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(
                  Color.searchAddressBackground,
                  in: RoundedRectangle(cornerRadius: 12)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12))
              }
              .buttonStyle(.plain)
              .rbwmSurfaceMotion()
              .accessibilityLabel("Show commit \(commit.shortHash): \(commit.subject)")
            }
            if hasMore {
              Button {
                Task { await loadMoreHistory() }
              } label: {
                if isLoadingMore {
                  ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .padding(9)
                } else {
                  Text("Load more")
                    .frame(maxWidth: .infinity)
                    .padding(9)
                }
              }
              .buttonStyle(.plain)
              .disabled(isLoadingMore)
              .accessibilityIdentifier("git.history.loadMore")
            }
            if let errorMessage {
              Text(errorMessage)
                .rbwmFont(size: 12)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .padding(.bottom, 4)
        }
        .scrollIndicators(.automatic)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .sheet(item: $selectedCommit) { commit in
      GitCommitDetailsSheet(
        commit: commit,
        root: status.root,
        gitOverridePath: gitOverridePath
      )
    }
    .task(id: "\(status.root.path):\(status.shortHead ?? "unborn")") {
      await loadHistory()
    }
  }

  private func loadHistory() async {
    isLoading = true
    commits = []
    hasMore = false
    errorMessage = nil
    defer { isLoading = false }
    guard status.shortHead != nil else {
      return
    }
    do {
      let page = try await loadPage(skip: 0)
      commits = page.commits
      hasMore = page.hasMore
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func loadMoreHistory() async {
    guard hasMore, !isLoading, !isLoadingMore else { return }
    isLoadingMore = true
    errorMessage = nil
    defer { isLoadingMore = false }
    do {
      let page = try await loadPage(skip: commits.count)
      commits.append(contentsOf: page.commits)
      hasMore = page.hasMore
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func loadPage(skip: Int) async throws -> (commits: [GitCommit], hasMore: Bool) {
    let page = try await service.commitHistory(
      in: status.root,
      limit: pageSize + 1,
      skip: skip,
      overridePath: gitOverridePath
    )
    return (Array(page.prefix(pageSize)), page.count > pageSize)
  }
}
