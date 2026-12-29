import SwiftUI

struct GitWorktreesSection: View {
    let worktrees: [GitWorktree]
    let activePath: URL
    let isWorking: Bool
    @Binding var path: String
    @Binding var branch: String
    let onOpen: (GitWorktree) -> Void
    let onRemove: (GitWorktree) -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Worktrees", systemImage: "rectangle.split.2x1")
                    .rbwmFont(size: 12, weight: .semibold)
                Spacer()
                Text(worktrees.count.formatted())
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
            }
            if worktrees.isEmpty {
                Text("No registered worktrees.")
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
            } else {
                ForEach(worktrees) { worktree in
                    worktreeRow(worktree)
                }
            }
            TextField("New worktree folder path", text: $path)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            TextField("New branch name", text: $branch)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            Button("Create worktree", action: onCreate)
                .buttonStyle(.borderless)
                .disabled(isWorking || path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text("Creating a worktree creates a new branch. Existing worktrees are never removed automatically.")
                .rbwmFont(size: 11)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.searchAddressBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
    }

    private func worktreeRow(_ worktree: GitWorktree) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(worktree.path.lastPathComponent)
                    .rbwmFont(size: 12, weight: .medium)
                    .lineLimit(1)
                Text(worktree.branch ?? (worktree.isDetached ? "Detached HEAD" : "No branch"))
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                Text(worktree.path.path)
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 2)
            Button("Open") { onOpen(worktree) }.buttonStyle(.borderless)
            Button("Remove") { onRemove(worktree) }
                .buttonStyle(.borderless)
                .disabled(isWorking || worktree.path.standardizedFileURL == activePath.standardizedFileURL)
        }
        .padding(8)
        .background(Color.searchAddressBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct GitHubStatusSection: View {
    let repositoryStatus: GitHubRepositoryStatus?
    let errorMessage: String?
    let isLoading: Bool
    let canRefresh: Bool
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("GitHub pull request & CI", systemImage: "checkmark.seal")
                    .rbwmFont(size: 12, weight: .semibold)
                Spacer()
                Button(action: onRefresh) {
                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isLoading || !canRefresh)
                .accessibilityIdentifier("git.githubStatus.refresh")
            }
            if let errorMessage {
                Text(errorMessage)
                    .rbwmFont(size: 11)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if let repositoryStatus {
                repositoryContent(repositoryStatus)
            } else {
                Text("Opt-in read-only lookup. Refresh uses the existing GitHub connection without requesting new permissions.")
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.searchAddressBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func repositoryContent(_ status: GitHubRepositoryStatus) -> some View {
        if let pullRequest = status.pullRequest {
            Link("PR #\(pullRequest.number) · \(pullRequest.title)", destination: pullRequest.htmlURL)
                .rbwmFont(size: 12)
                .lineLimit(2)
            Text(pullRequest.draft ? "Draft pull request" : "Open pull request")
                .rbwmFont(size: 11)
                .foregroundStyle(Color.textSecondary)
            if status.checks.isEmpty {
                Text("No check runs were returned for this pull-request head.")
                    .rbwmFont(size: 11)
                    .foregroundStyle(Color.textSecondary)
            } else {
                ForEach(status.checks.prefix(8)) { check in
                    checkRow(check)
                }
            }
        } else {
            Text("No open pull request was found for this branch.")
                .rbwmFont(size: 11)
                .foregroundStyle(Color.textSecondary)
        }
        Text(status.repositorySlug + " · " + status.branch)
            .rbwmFont(size: 11)
            .foregroundStyle(Color.textSecondary)
            .lineLimit(1)
    }

    private func checkRow(_ check: GitHubCheckRun) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol(for: check))
                .foregroundStyle(color(for: check))
            if let url = check.htmlURL {
                Link(check.name, destination: url).lineLimit(1)
            } else {
                Text(check.name).lineLimit(1)
            }
            Spacer(minLength: 2)
            Text(check.conclusion ?? check.status)
                .rbwmFont(size: 11)
                .foregroundStyle(Color.textSecondary)
        }
        .rbwmFont(size: 11)
    }

    private func symbol(for check: GitHubCheckRun) -> String {
        guard check.status == "completed" else { return "clock" }
        switch check.conclusion {
        case "success", "neutral", "skipped": return "checkmark.circle.fill"
        case "failure", "timed_out", "action_required", "startup_failure": return "xmark.circle.fill"
        case "cancelled": return "minus.circle.fill"
        default: return "questionmark.circle"
        }
    }

    private func color(for check: GitHubCheckRun) -> Color {
        guard check.status == "completed" else { return .secondary }
        switch check.conclusion {
        case "success", "neutral", "skipped": return .green
        case "failure", "timed_out", "action_required", "startup_failure": return .red
        case "cancelled": return .secondary
        default: return .orange
        }
    }
}
