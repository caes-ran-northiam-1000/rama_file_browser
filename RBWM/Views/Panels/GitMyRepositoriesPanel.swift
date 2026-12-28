import AppKit
import SwiftUI

private enum GitRepositorySort: String, CaseIterable, Identifiable {
    case recentlyPushed
    case mostStars
    case mostForks
    case name

    var id: Self { self }

    var title: String {
        switch self {
        case .recentlyPushed: "Recently pushed"
        case .mostStars: "Most stars"
        case .mostForks: "Most forks"
        case .name: "Name"
        }
    }
}

private struct GitRepositoryEditTarget: Identifiable {
    let id = UUID()
    let repository: GitHubAccountRepository?

    static var create: GitRepositoryEditTarget { GitRepositoryEditTarget(repository: nil) }
    static func edit(_ repository: GitHubAccountRepository) -> GitRepositoryEditTarget {
        GitRepositoryEditTarget(repository: repository)
    }
}

struct GitMyRepositoriesPanel: View {
    @State private var repositories: [GitHubAccountRepository] = []
    @State private var profile: GitHubAccountProfile?
    @State private var searchText = ""
    @State private var sort = GitRepositorySort.recentlyPushed
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var isConnected = false
    @State private var refreshGeneration = 0
    @State private var editTarget: GitRepositoryEditTarget?
    @State private var service = GitHubRepositoryService()

    private var visibleRepositories: [GitHubAccountRepository] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = repositories.filter { repository in
            query.isEmpty
                || repository.name.localizedCaseInsensitiveContains(query)
                || repository.fullName.localizedCaseInsensitiveContains(query)
                || (repository.description ?? "").localizedCaseInsensitiveContains(query)
                || (repository.language ?? "").localizedCaseInsensitiveContains(query)
                || (repository.topics ?? []).contains { $0.localizedCaseInsensitiveContains(query) }
        }
        switch sort {
        case .recentlyPushed:
            return filtered.sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        case .mostStars:
            return filtered.sorted { $0.stargazersCount > $1.stargazersCount }
        case .mostForks:
            return filtered.sorted { $0.forksCount > $1.forksCount }
        case .name:
            return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private var starTotal: Int { repositories.reduce(0) { $0 + $1.stargazersCount } }
    private var forkTotal: Int { repositories.reduce(0) { $0 + $1.forksCount } }
    private var issueTotal: Int { repositories.reduce(0) { $0 + $1.openIssuesCount } }
    private var languageSummary: String {
        let languages = visibleRepositories.compactMap(\.language)
        guard let top = Dictionary(grouping: languages, by: { $0 })
            .max(by: { $0.value.count < $1.value.count }) else { return "No language data" }
        return "\(top.key) · \(top.value.count) repositories"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            accountHeader
            if !isConnected && isLoading {
                ProgressView("Checking GitHub connection…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !isConnected {
                VStack(spacing: 10) {
                    ContentUnavailableView(
                        "Connect GitHub",
                        systemImage: "person.crop.circle.badge.exclamationmark",
                        description: Text("Connect your GitHub account in Settings → Git & GitHub to browse and manage public repositories.")
                    )
                    SettingsLink {
                        Label("Open Git & GitHub Settings", systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("git.myRepo.settings")
                    if let loadError {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                insights
                repositoryToolbar
                if isLoading && repositories.isEmpty {
                    ProgressView("Loading your repositories…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError, repositories.isEmpty {
                    ContentUnavailableView(
                        "Repositories unavailable",
                        systemImage: "exclamationmark.icloud",
                        description: Text(loadError)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleRepositories.isEmpty {
                    ContentUnavailableView(
                        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "No public repositories yet"
                            : "No matching repositories",
                        systemImage: "shippingbox",
                        description: Text(
                            searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "Create your first public repository or refresh this view."
                                : "Try another repository name, language or topic."
                        )
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    repositoryGrid
                }
            }
            if let loadError, !repositories.isEmpty {
                Label(loadError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await refresh() }
        .onDisappear {
            refreshGeneration &+= 1
            isLoading = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmGitHubConnectionChanged)) { _ in
            Task { await refresh() }
        }
        .sheet(item: $editTarget) { target in
            GitHubRepositoryEditorSheet(target: target) { draft in
                if let repository = target.repository {
                    _ = try await service.updatePublicRepository(repository, draft: draft)
                } else {
                    _ = try await service.createPublicRepository(draft)
                }
                await refresh()
            }
        }
    }

    private var accountHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.themeAccent.opacity(0.13))
                Text(String((profile?.login ?? "G").prefix(1)).uppercased())
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.themeAccent)
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text("My Repo")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Text(profile.map { "@\($0.login) · \($0.publicRepos) public repositories" } ?? "Your GitHub account")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            Spacer()
            Button {
                editTarget = .create
            } label: {
                Label("New Repository", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!isConnected)
            .accessibilityIdentifier("git.myRepo.create")
            Button {
                Task { await refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isLoading || !isConnected)
            .accessibilityLabel("Refresh repositories")
        }
        .padding(.bottom, 2)
    }

    private var insights: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
            GitRepositoryMetric(title: "Public repos", value: repositories.count.formatted(), symbol: "folder.badge.gearshape")
            GitRepositoryMetric(title: "Stars", value: starTotal.formatted(), symbol: "star")
            GitRepositoryMetric(title: "Forks", value: forkTotal.formatted(), symbol: "tuningfork")
            GitRepositoryMetric(title: "Open issues & PRs", value: issueTotal.formatted(), symbol: "exclamationmark.bubble")
        }
    }

    private var repositoryToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("Search repositories, languages or topics", text: $searchText)
                    .rbwmTextInputShortcutScope()
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("git.myRepo.search")
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 10))
            Picker("Sort", selection: $sort) {
                ForEach(GitRepositorySort.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 155)
        }
    }

    private var repositoryGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 11), GridItem(.flexible(), spacing: 11)], spacing: 11) {
                ForEach(visibleRepositories) { repository in
                    repositoryCard(repository)
                }
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.automatic)
        .overlay(alignment: .bottomLeading) {
            Text("\(visibleRepositories.count) shown · \(languageSummary)")
                .font(.caption2)
                .foregroundStyle(Color.textSecondary)
                .padding(.top, 5)
        }
    }

    private func repositoryCard(_ repository: GitHubAccountRepository) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            repositoryCardHeading(repository)
            Text(repositoryDescription(repository))
                .font(.system(size: 11))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
            repositoryCardMetrics(repository)
            repositoryCardFooter(repository)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
        .rbwmSurfaceMotion()
        .accessibilityIdentifier("git.myRepo.\(repository.id)")
    }

    private func repositoryCardHeading(_ repository: GitHubAccountRepository) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: repository.isArchived ? "archivebox" : (repository.isFork ? "arrow.triangle.branch" : "book.closed"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.themeAccent)
            VStack(alignment: .leading, spacing: 3) {
                Text(repository.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(repository.isArchived ? "Archived" : (repository.isFork ? "Fork" : "Public repository"))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 4)
            Button {
                NSWorkspace.shared.open(repository.htmlURL)
            } label: {
                Image(systemName: "arrow.up.right")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Open \(repository.fullName) on GitHub")
        }
    }

    private func repositoryDescription(_ repository: GitHubAccountRepository) -> String {
        repository.description
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 } ?? "No description added."
    }

    private func repositoryCardMetrics(_ repository: GitHubAccountRepository) -> some View {
        HStack(spacing: 11) {
            if let language = repository.language {
                Label(language, systemImage: "circle.fill")
            }
            Label(repository.stargazersCount.formatted(), systemImage: "star")
            Label(repository.forksCount.formatted(), systemImage: "tuningfork")
            Label(repository.openIssuesCount.formatted(), systemImage: "exclamationmark.bubble")
        }
        .font(.system(size: 10))
        .foregroundStyle(Color.textSecondary)
    }

    private func repositoryCardFooter(_ repository: GitHubAccountRepository) -> some View {
        HStack {
            Text("Pushed \(repository.pushedAt?.formatted(.relative(presentation: .named)) ?? "—")")
                .font(.system(size: 10))
                .foregroundStyle(Color.textSecondary)
            Spacer()
            repositoryActionsMenu(repository)
        }
    }

    private func repositoryActionsMenu(_ repository: GitHubAccountRepository) -> some View {
        Menu {
            Button("Open on GitHub", systemImage: "arrow.up.right") {
                NSWorkspace.shared.open(repository.htmlURL)
            }
            Button("Copy HTTPS clone URL", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(repository.cloneURL.absoluteString, forType: .string)
            }
            if let sshURL = repository.sshURL {
                Button("Copy SSH clone URL", systemImage: "terminal") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sshURL, forType: .string)
                }
            }
            Divider()
            Button("Edit repository details…", systemImage: "slider.horizontal.3") {
                editTarget = .edit(repository)
            }
            .disabled(repository.isArchived || repository.isDisabled)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 25)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Actions for \(repository.name)")
    }

    @MainActor
    private func refresh() async {
        refreshGeneration &+= 1
        let requestGeneration = refreshGeneration
        isLoading = true
        loadError = nil
        defer { finishRefresh(generation: requestGeneration) }

        let hasConnection: Bool
        do {
            hasConnection = try GitHubCredentialStore.currentConnection() != nil
        } catch {
            guard isCurrentRefresh(requestGeneration) else { return }
            clearAccountState()
            loadError = error.localizedDescription
            return
        }

        guard isCurrentRefresh(requestGeneration) else { return }
        guard hasConnection else {
            clearAccountState()
            return
        }
        isConnected = true

        do {
            try await loadAccountAndRepositories(generation: requestGeneration)
        } catch {
            guard isCurrentRefresh(requestGeneration) else { return }
            applyRefreshError(error)
        }
    }

    @MainActor
    private func loadAccountAndRepositories(generation: Int) async throws {
        async let accountTask = service.accountProfile()
        async let repositoriesTask = service.listOwnedPublicRepositories()
        let (account, fetchedRepositories) = try await (accountTask, repositoriesTask)
        guard isCurrentRefresh(generation) else { return }
        profile = account
        repositories = fetchedRepositories
    }

    @MainActor
    private func applyRefreshError(_ error: Error) {
        loadError = error.localizedDescription
        guard let apiError = error as? GitHubRepositoryAPIError else { return }
        switch apiError {
        case .missingCredential, .authenticationFailed:
            clearAccountState()
        default:
            // Keep the last successful account snapshot visible after network or server failures.
            break
        }
    }

    @MainActor
    private func clearAccountState() {
        isConnected = false
        profile = nil
        repositories = []
    }

    @MainActor
    private func finishRefresh(generation: Int) {
        if generation == refreshGeneration {
            isLoading = false
        }
    }

    @MainActor
    private func isCurrentRefresh(_ generation: Int) -> Bool {
        generation == refreshGeneration && !Task.isCancelled
    }
}

private struct GitRepositoryMetric: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.textSecondary)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .rbwmSurfaceMotion()
    }
}

private struct GitHubRepositoryEditorSheet: View {
    let target: GitRepositoryEditTarget
    let onSave: (GitHubRepositoryDraft) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var summary: String
    @State private var homepage: String
    @State private var hasIssues: Bool
    @State private var hasWiki: Bool
    @State private var initializeWithReadme = true
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(target: GitRepositoryEditTarget, onSave: @escaping (GitHubRepositoryDraft) async throws -> Void) {
        self.target = target
        self.onSave = onSave
        let repository = target.repository
        _name = State(initialValue: repository?.name ?? "")
        _summary = State(initialValue: repository?.description ?? "")
        _homepage = State(initialValue: repository?.homepage ?? "")
        _hasIssues = State(initialValue: repository?.hasIssues ?? true)
        _hasWiki = State(initialValue: repository?.hasWiki ?? true)
    }

    private var draft: GitHubRepositoryDraft {
        GitHubRepositoryDraft(
            name: name,
            summary: summary,
            homepage: homepage,
            hasIssues: hasIssues,
            hasWiki: hasWiki,
            initializeWithReadme: initializeWithReadme
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(target.repository == nil ? "Create public repository" : "Repository details")
                    .font(.title2.weight(.bold))
                Text(target.repository == nil
                    ? "Create a repository on your GitHub account. It will be public."
                    : "Update the description, homepage and collaboration features.")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            if target.repository == nil {
                TextField("Repository name", text: $name)
                    .rbwmTextInputShortcutScope()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("git.myRepo.name")
            } else {
                LabeledContent("Repository", value: target.repository?.fullName ?? "")
            }
            TextField("Short description", text: $summary, axis: .vertical)
                .rbwmTextInputShortcutScope()
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            TextField("Homepage URL (optional)", text: $homepage)
                .rbwmTextInputShortcutScope()
                .textFieldStyle(.roundedBorder)
            Toggle("Issues", isOn: $hasIssues)
            Toggle("Wiki", isOn: $hasWiki)
            if target.repository == nil {
                Toggle("Initialize with a README", isOn: $initializeWithReadme)
                Label("Visibility: Public", systemImage: "globe")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.themeAccent)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(target.repository == nil ? "Create Repository" : "Save Changes") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
                .accessibilityIdentifier("git.myRepo.save")
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(Color.canvasBackground)
        .onChange(of: draft) { _, _ in errorMessage = nil }
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        guard draft.validationMessage == nil else {
            errorMessage = draft.validationMessage
            return
        }
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                try await onSave(draft)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
