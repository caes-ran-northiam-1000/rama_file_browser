import AppKit
import SwiftUI

@MainActor
struct NorthPoleMainView: View {
    @AppStorage("northpole.repositories.v1") private var savedRepositoryPaths = "[]"
    @AppStorage("northpole.selectedRepositoryPath") private var savedSelectedRepositoryPath = ""
    @State private var repositories: [URL] = []
    @State private var selectedRepositoryPath: String?
    @State private var filterText = ""
    @State private var isDropTargeted = false
    @State private var isImporting = false
    @State private var errorMessage: String?

    private var visibleRepositories: [URL] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return repositories }
        return repositories.filter {
            $0.lastPathComponent.localizedCaseInsensitiveContains(query)
                || $0.path.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedRepository: URL? {
        guard let selectedRepositoryPath else { return nil }
        return repositories.first { $0.path == selectedRepositoryPath }
    }

    var body: some View {
        NavigationSplitView {
            repositorySidebar
                .navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 380)
        } detail: {
            repositoryDetail
        }
        .navigationSplitViewStyle(.balanced)
        .background(Color.canvasBackground.ignoresSafeArea())
        .rbwmAppearance()
        .onAppear(perform: restoreRepositories)
        .onChange(of: selectedRepositoryPath) { _, newPath in
            savedSelectedRepositoryPath = newPath ?? ""
        }
    }

    private var repositorySidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "snowflake")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.themeAccent)
                    .frame(width: 36, height: 36)
                    .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("NorthPole")
                        .rbwmFont(size: 16, weight: .bold)
                    Text("Git Operations")
                        .rbwmFont(size: 11)
                        .foregroundStyle(Color.textSecondary)
                }
                Spacer(minLength: 0)
                Button(action: chooseRepositories) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .help("Add Git repositories")
                .disabled(isImporting)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            HStack {
                Text("Repositories")
                    .rbwmFont(size: 13, weight: .semibold)
                Spacer()
                Text(repositories.count.formatted())
                    .rbwmFont(size: 11, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(Color.textSecondary)
            }
            .padding(.horizontal, 14)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.textSecondary)
                TextField("Filter repositories", text: $filterText)
                    .rbwmTextInputShortcutScope()
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Filter repositories")
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 12)

            if repositories.isEmpty {
                ContentUnavailableView(
                    "No repositories yet",
                    systemImage: "externaldrive.badge.plus",
                    description: Text("Add one or several local Git repositories to get started.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleRepositories.isEmpty {
                ContentUnavailableView.search(text: filterText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedRepositoryPath) {
                    ForEach(visibleRepositories, id: \.path) { repository in
                        repositoryRow(repository)
                            .tag(repository.path)
                            .contextMenu {
                                Button("Remove from NorthPole") {
                                    removeRepository(repository)
                                }
                            }
                    }
                }
                .listStyle(.sidebar)
            }

            dropTarget
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            if isImporting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking repositories…")
                        .rbwmFont(size: 11)
                        .foregroundStyle(Color.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .rbwmFont(size: 11)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
        }
        .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.sidePanelBackground)
        .dropDestination(
            for: URL.self,
            action: { droppedURLs, _ in
                addRepositories(droppedURLs)
                return true
            },
            isTargeted: { isDropTargeted = $0 }
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: chooseRepositories) {
                    Label("Add Repositories", systemImage: "plus")
                }
                .disabled(isImporting)
            }
        }
    }

    private var dropTarget: some View {
        VStack(spacing: 6) {
            Image(systemName: isDropTargeted ? "arrow.down.to.line" : "folder.badge.plus")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.themeAccent)
            Text(isDropTargeted ? "Release to add repositories" : "Drop repositories anywhere in this sidebar")
                .rbwmFont(size: 11, weight: .semibold)
                .multilineTextAlignment(.center)
            Text("One or several Git folders")
                .rbwmFont(size: 10)
                .foregroundStyle(Color.textSecondary)
            Button("Choose Folders…", action: chooseRepositories)
                .buttonStyle(.link)
                .rbwmFont(size: 11, weight: .medium)
                .disabled(isImporting)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            isDropTargeted ? Color.themeAccent.opacity(0.1) : Color.cardBackground,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.themeAccent.opacity(0.7) : Color.primary.opacity(0.12),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                )
        }
        .accessibilityLabel("Drop one or more Git repository folders here")
    }

    private var repositoryDetail: some View {
        Group {
            if let selectedRepository {
                GitPanel(folderURL: selectedRepository, isStandalone: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(20)
            } else {
                ContentUnavailableView(
                    "Select a repository",
                    systemImage: "arrow.triangle.branch",
                    description: Text("Choose a repository from the sidebar, or drop folders there to add more.")
                )
            }
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
        .background(Color.canvasBackground.ignoresSafeArea())
    }

    private func repositoryRow(_ repository: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.themeAccent)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.lastPathComponent)
                    .rbwmFont(size: 12, weight: .semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text((repository.path as NSString).abbreviatingWithTildeInPath)
                    .rbwmFont(size: 10)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func restoreRepositories() {
        guard let data = savedRepositoryPaths.data(using: .utf8) else {
            errorMessage = "The saved repository list could not be decoded."
            return
        }
        do {
            let paths = try JSONDecoder().decode([String].self, from: data)
            repositories = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
            let savedSelectionIsAvailable = repositories.contains {
                $0.path == savedSelectedRepositoryPath
            }
            selectedRepositoryPath = savedSelectionIsAvailable
                ? savedSelectedRepositoryPath
                : repositories.first?.path
        } catch {
            errorMessage = "The saved repository list could not be loaded: \(error.localizedDescription)"
        }
    }

    private func chooseRepositories() {
        let panel = NSOpenPanel()
        panel.title = "Add Git Repositories"
        panel.message = "Choose one or several local repository folders."
        panel.prompt = "Add Repositories"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK else { return }
        addRepositories(panel.urls)
    }

    private func addRepositories(_ candidates: [URL]) {
        guard !candidates.isEmpty else { return }
        isImporting = true
        errorMessage = nil

        Task {
            var accepted: [URL] = []
            var failures: [String] = []
            for candidate in candidates {
                let folder = candidate.standardizedFileURL
                do {
                    let values = try folder.resourceValues(forKeys: [.isDirectoryKey])
                    guard values.isDirectory == true else {
                        failures.append("\(folder.lastPathComponent) is not a folder.")
                        continue
                    }
                    guard let status = try await GitService().status(for: folder) else {
                        failures.append("\(folder.lastPathComponent) is not a Git repository.")
                        continue
                    }
                    accepted.append(status.root.standardizedFileURL)
                } catch {
                    failures.append("\(folder.lastPathComponent): \(error.localizedDescription)")
                }
            }

            var merged = repositories
            var knownPaths = Set(merged.map(\.path))
            for repository in accepted where knownPaths.insert(repository.path).inserted {
                merged.append(repository)
            }
            repositories = merged
            if selectedRepositoryPath == nil, let first = accepted.first {
                selectedRepositoryPath = first.path
            }
            persistRepositories()
            errorMessage = failures.isEmpty ? nil : failures.joined(separator: "\n")
            isImporting = false
        }
    }

    private func removeRepository(_ repository: URL) {
        repositories.removeAll { $0.path == repository.path }
        if selectedRepositoryPath == repository.path {
            selectedRepositoryPath = repositories.first?.path
        }
        persistRepositories()
    }

    private func persistRepositories() {
        do {
            let data = try JSONEncoder().encode(repositories.map(\.path))
            guard let json = String(data: data, encoding: .utf8) else {
                errorMessage = "The repository list could not be saved as UTF-8."
                return
            }
            savedRepositoryPaths = json
        } catch {
            errorMessage = "The repository list could not be saved: \(error.localizedDescription)"
        }
    }
}

