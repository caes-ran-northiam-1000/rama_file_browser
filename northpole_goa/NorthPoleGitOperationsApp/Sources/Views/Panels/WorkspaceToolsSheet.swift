import AppKit
import SwiftUI

struct WorkspaceToolsSheet: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    let rootURL: URL
    @Environment(\.dismiss) private var dismiss

    @State private var selection = "Storage"
    @State private var storageReport: StorageAnalyticsReport?
    @State private var storageError: String?
    @State private var isAnalyzing = false
    @State private var smartFolders: [SmartFolderDefinition] = []
    @State private var smartFolderName = "Saved Search"
    @State private var additionalSmartFolderRoots: [URL] = []
    @State private var smartFolderError: String?
    @State private var previewItems: [FileItem] = []
    @State private var isResolving = false
    @State private var comparisonFolder: URL?
    @State private var comparison: FolderComparisonResult?
    @State private var comparisonInProgress = false
    @State private var comparisonError: String?
    @State private var hashContent = false
    @State private var syncDirection = FolderComparisonDirection.twoWay
    @State private var syncPlan: FolderSynchronizationPlan?
    @State private var confirmSync = false
    @State private var syncMessage: String?
    @State private var history: [OperationHistoryRecord] = []
    @State private var historyError: String?
    @State private var profile: FolderViewProfile?
    @State private var profileMessage: String?
    @State private var commandQuery = ""

    private let sections = ["Storage", "Smart Folders", "Compare", "Duplicates", "Remote", "Operations", "Profiles", "Commands"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "square.grid.2x2").rbwmFont(size: 22, weight: .bold).foregroundStyle(Color.themeAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Workspace Tools").rbwmFont(size: 22, weight: .semibold)
                    Text(rootURL.path).rbwmFont(size: 12).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("Workspace Tool", selection: $selection) {
                ForEach(sections, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            Group {
                switch selection {
                case "Storage": storagePanel
                case "Smart Folders": smartFoldersPanel
                case "Compare": comparePanel
                case "Duplicates": DuplicateCleanupPanel(rootURL: rootURL)
                case "Remote": RemoteBrowserPanel()
                case "Operations": operationsPanel
                case "Profiles": profilesPanel
                default: commandsPanel
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(16)
        .frame(minWidth: 820, minHeight: 610)
        .task { await refreshSavedData() }
        .confirmationDialog("Apply the reviewed synchronization plan?", isPresented: $confirmSync, titleVisibility: .visible) {
            Button("Copy \(syncPlan?.actions.count ?? 0) planned item(s)") {
                Task { await applySynchronization() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only missing items in the selected direction will be copied. Existing differences are listed as conflicts. No files will be deleted.")
        }
    }

    private var storagePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Storage analysis").rbwmFont(size: 17, weight: .semibold)
                    Text("Recursive usage, largest files, file types and largest child folders.")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Button(isAnalyzing ? "Analyzing…" : "Analyze Folder", systemImage: "chart.treemap") {
                    Task { await analyzeStorage() }
                }
                .disabled(isAnalyzing)
            }
            if isAnalyzing { ProgressView() }
            if let storageError {
                ContentUnavailableView("Analysis failed", systemImage: "exclamationmark.triangle", description: Text(storageError))
            } else if let storageReport {
                HStack(spacing: 16) {
                    metric("Logical size", ByteFormat.string(from: storageReport.overall.logicalBytes))
                    metric("On-disk estimate", ByteFormat.string(from: storageReport.overall.allocatedBytes))
                    metric("Files", storageReport.overall.files.formatted())
                    metric("Folders", storageReport.overall.directories.formatted())
                }
                Divider()
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Largest child folders").rbwmFont(size: 15, weight: .semibold)
                        ForEach(storageReport.largestChildFolders) { child in
                            HStack {
                                Text(child.name).lineLimit(1)
                                Spacer()
                                Text(ByteFormat.string(from: child.logicalBytes)).monospacedDigit()
                            }.rbwmFont(size: 12)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("By file type").rbwmFont(size: 15, weight: .semibold)
                        ForEach(storageReport.typeBreakdown.prefix(8)) { type in
                            HStack {
                                Text(type.fileExtension)
                                Spacer()
                                Text(ByteFormat.string(from: type.logicalBytes)).monospacedDigit()
                            }.rbwmFont(size: 12)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                Text("Largest files").rbwmFont(size: 15, weight: .semibold)
                ForEach(storageReport.largestFiles.prefix(8)) { file in
                    HStack {
                        Text(file.name).lineLimit(1)
                        Spacer()
                        Text(ByteFormat.string(from: file.logicalBytes)).rbwmFont(size: 12).monospacedDigit()
                        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                            .buttonStyle(.borderless)
                    }
                }
            } else {
                ContentUnavailableView("Analyze this folder", systemImage: "chart.bar.xaxis",
                    description: Text("Run a scan to inspect file types, child folders and the largest files."))
            }
            Spacer(minLength: 0)
        }
    }

    private var smartFoldersPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Saved Smart Folders").rbwmFont(size: 17, weight: .semibold)
            Text("Smart Folders store query definitions rather than stale file lists.")
                .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            HStack {
                TextField("Smart Folder name", text: $smartFolderName).textFieldStyle(.roundedBorder).rbwmTextInputShortcutScope()
                Button("Save Current Search") { Task { await saveSmartFolder() } }
                    .disabled(currentSearch == nil)
            }
            HStack {
                Button("Add Search Roots…", systemImage: "folder.badge.plus") {
                    chooseSmartFolderRoots()
                }.disabled(currentSearch == nil || currentSearch?.scope == .global)
                Text("\(additionalSmartFolderRoots.count) additional root(s)")
                    .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                Spacer()
                if !additionalSmartFolderRoots.isEmpty {
                    Button("Clear") { additionalSmartFolderRoots.removeAll() }
                        .buttonStyle(.borderless)
                }
            }
            ForEach(additionalSmartFolderRoots, id: \.self) { root in
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(Color.textSecondary)
                    Text(root.path).rbwmFont(size: 12).lineLimit(1)
                    Spacer()
                    Button(role: .destructive) {
                        additionalSmartFolderRoots.removeAll { $0 == root }
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove search root \(root.lastPathComponent)")
                }
            }
            if currentSearch == nil {
                Text("Open a search in this tab to save its query and active filters.")
                    .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            } else if currentSearch?.scope == .global {
                Text("Global searches run once across the indexed locations; additional folder roots are not needed.")
                    .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            }
            if let smartFolderError {
                Text(smartFolderError).rbwmFont(size: 12).foregroundStyle(.red)
            }
            List {
                ForEach(smartFolders) { definition in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(definition.name).rbwmFont(size: 15, weight: .semibold)
                            Spacer()
                            Button(isResolving ? "Loading…" : "Preview") { Task { await preview(definition) } }
                                .disabled(isResolving)
                            Button(role: .destructive) {
                                Task { await deleteSmartFolder(definition.id) }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete \(definition.name)")
                        }
                        Text(definition.queryText).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                        Text("\(definition.roots.count) root(s) · \(definition.scope.rawValue)")
                            .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                    }
                    .padding(.vertical, 3)
                }
            }
            .listStyle(.inset)
            if !previewItems.isEmpty {
                Text("Preview · \(previewItems.count) matches").rbwmFont(size: 15, weight: .semibold)
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(previewItems.prefix(60)) { item in
                            HStack {
                                Image(systemName: item.isDirectory ? "folder" : "doc")
                                Text(item.name).lineLimit(1)
                                Spacer()
                                Text(item.url.deletingLastPathComponent().path)
                                    .rbwmFont(size: 11).foregroundStyle(Color.textSecondary).lineLimit(1)
                            }.rbwmFont(size: 12)
                        }
                    }
                }.frame(maxHeight: 130)
            }
        }
    }

    private var comparePanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Folder comparison and synchronization").rbwmFont(size: 17, weight: .semibold)
            Text("Compare relative paths and metadata, optionally verify content hashes, and build a copy-only synchronization plan.")
                .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Left").rbwmFont(size: 12, weight: .semibold)
                    Text(rootURL.path).rbwmFont(size: 12).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(Color.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Right").rbwmFont(size: 12, weight: .semibold)
                    Text(comparisonFolder?.path ?? "Choose a folder…")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                Spacer()
                Button("Choose Folder…", action: chooseComparisonFolder)
            }
            Toggle("Verify matching-size files with SHA-256", isOn: $hashContent)
            HStack {
                Button("Compare") { Task { await compareFolders() } }
                    .disabled(comparisonFolder == nil)
                Picker("Direction", selection: $syncDirection) {
                    Text("Left → Right").tag(FolderComparisonDirection.leftToRight)
                    Text("Right → Left").tag(FolderComparisonDirection.rightToLeft)
                    Text("Two way").tag(FolderComparisonDirection.twoWay)
                }.frame(width: 175)
                Button("Build Plan") { buildSyncPlan() }.disabled(comparison == nil)
                Button("Apply Copies…") { confirmSync = true }.disabled(syncPlan?.actions.isEmpty != false)
            }
            if let comparisonError { Text(comparisonError).rbwmFont(size: 12).foregroundStyle(.red) }
            if let syncMessage { Text(syncMessage).rbwmFont(size: 12).foregroundStyle(Color.textSecondary) }
            if let comparison {
                HStack(spacing: 13) {
                    metric("Left only", comparison.count(for: .leftOnly).formatted())
                    metric("Right only", comparison.count(for: .rightOnly).formatted())
                    metric("Different", comparison.count(for: .different).formatted())
                    metric("Identical", comparison.count(for: .identical).formatted())
                }
                if comparison.wasTruncated {
                    Label("Comparison reached its safety limit; results are partial.", systemImage: "exclamationmark.triangle")
                        .rbwmFont(size: 12).foregroundStyle(.orange)
                }
                if let syncPlan {
                    Text("\(syncPlan.actions.count) copy action(s) · \(syncPlan.conflicts.count) conflict(s) · \(ByteFormat.string(from: syncPlan.estimatedBytes)) estimated")
                        .rbwmFont(size: 12, weight: .medium)
                    Text("No deletion actions are generated. Existing differences are never overwritten automatically.")
                        .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                }
                List(comparison.entries.prefix(250)) { entry in
                    HStack {
                        Image(systemName: icon(for: entry.status))
                        Text(entry.relativePath).lineLimit(1)
                        Spacer()
                        Text(entry.status.rawValue).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                    }
                }.listStyle(.inset)
            } else {
                Spacer()
                ContentUnavailableView("Choose two folders to compare", systemImage: "arrow.left.arrow.right")
                Spacer()
            }
        }
    }

    private var operationsPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Operation journal").rbwmFont(size: 17, weight: .semibold)
                Spacer()
                Button("Refresh") { Task { await refreshHistory() } }
            }
            Text("Recent operation checkpoints are shared across windows and launches. Paths and file contents are not stored.")
                .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            if let historyError { Text(historyError).rbwmFont(size: 12).foregroundStyle(.red) }
            List(history) { record in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(record.title).rbwmFont(size: 15, weight: .medium)
                        Spacer()
                        Text(record.state).rbwmFont(size: 12, weight: .semibold)
                    }
                    HStack {
                        Text("\(record.completedItems) succeeded · \(record.processedItems)/\(record.totalItems) processed")
                        Spacer()
                        if record.bytesTotal > 0 {
                            Text("\(ByteFormat.string(from: record.bytesProcessed)) / \(ByteFormat.string(from: record.bytesTotal))")
                        }
                    }.rbwmFont(size: 12).monospacedDigit().foregroundStyle(Color.textSecondary)
                    Text(record.updatedAt.formatted(date: .abbreviated, time: .shortened))
                        .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                }.padding(.vertical, 3)
            }.listStyle(.inset)
        }
    }

    private var profilesPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Per-folder view profile").rbwmFont(size: 17, weight: .semibold)
            Text("Save and restore view mode, sorting and filters for this folder without replacing the current workspace.")
                .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            HStack {
                Button("Save Current Profile") { Task { await saveProfile() } }
                Button("Restore Saved Profile") { Task { await restoreProfile() } }.disabled(profile == nil)
                Button("Delete Profile", role: .destructive) { Task { await deleteProfile() } }.disabled(profile == nil)
            }
            if let profile {
                Text(profile.folderPath).rbwmFont(size: 12).textSelection(.enabled)
                Text("\(profile.viewMode.rawValue) · \(profile.sortKey.rawValue) · \(profile.filters.isEmpty ? "No filters" : "Filters saved")")
                    .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                Text("Updated \(profile.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
            } else {
                ContentUnavailableView("No saved profile", systemImage: "slider.horizontal.3")
            }
            if let profileMessage { Text(profileMessage).rbwmFont(size: 12).foregroundStyle(Color.textSecondary) }
            Spacer()
        }
    }

    private var commandsPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Command palette").rbwmFont(size: 17, weight: .semibold)
            TextField("Find a command…", text: $commandQuery).textFieldStyle(.roundedBorder).rbwmTextInputShortcutScope()
            List {
                command("Grid View", "Switch to Grid") { tab.viewMode = .grid }
                command("List View", "Switch to List") { tab.viewMode = .list }
                command("Columns View", "Switch to Columns") { tab.viewMode = .columns }
                command("Gallery View", "Switch to Gallery") { tab.viewMode = .gallery }
                command("Sort by Name", "Alphabetical order") { tab.sortKey = .name }
                command("Sort by Date Modified", "Newest or oldest first") { tab.sortKey = .dateModified }
                command("Sort by Size", "Largest or smallest first") { tab.sortKey = .size }
                command("Toggle Hidden Files", "Show or hide hidden entries") { window.showHidden.toggle() }
                command("Reveal Current Folder", "Open this folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([rootURL])
                }
                command("Reveal Selected Items", "Select current tab selection in Finder") {
                    let urls = tab.items.filter { tab.selection.contains($0.id) }.map(\.url)
                    if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                }
            }.listStyle(.inset)
        }
    }

    private var currentSearch: SearchQuery? {
        guard case .search(let query) = tab.location else { return nil }
        return query
    }

    private func command(_ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Group {
            if commandQuery.isEmpty || title.localizedCaseInsensitiveContains(commandQuery) {
                Button(action: action) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).rbwmFont(size: 15, weight: .medium)
                            Text(detail).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.turn.down.right").foregroundStyle(Color.textSecondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            Text(value).rbwmFont(size: 17, weight: .semibold).monospacedDigit()
        }
    }

    private func icon(for status: FolderComparisonStatus) -> String {
        switch status {
        case .leftOnly: "arrow.left"
        case .rightOnly: "arrow.right"
        case .identical: "equal"
        case .different: "exclamationmark.circle"
        }
    }

    @MainActor
    private func refreshSavedData() async {
        do {
            smartFolders = try await SmartFolderStore.shared.all()
        } catch {
            smartFolderError = error.localizedDescription
        }
        await refreshHistory()
        do {
            profile = try await ViewProfileStore.shared.profile(for: rootURL)
        } catch {
            profileMessage = error.localizedDescription
        }
    }

    @MainActor
    private func analyzeStorage() async {
        isAnalyzing = true
        storageReport = nil
        storageError = nil
        defer { isAnalyzing = false }
        do {
            storageReport = try await StorageAnalyticsService().analyze(rootURL)
        } catch { storageError = error.localizedDescription }
    }

    @MainActor
    private func chooseSmartFolderRoots() {
        let panel = NSOpenPanel()
        panel.title = "Add search roots"
        panel.prompt = "Add"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = rootURL
        let baseRoot = (currentSearch?.root ?? rootURL).standardizedFileURL
        panel.begin { response in
            guard response == .OK else { return }
            Task { @MainActor in
                let selected = panel.urls.map(\.standardizedFileURL).filter { $0 != baseRoot }
                additionalSmartFolderRoots = Array(Set(additionalSmartFolderRoots + selected)).sorted {
                    $0.path.localizedStandardCompare($1.path) == .orderedAscending
                }
            }
        }
    }

    @MainActor
    private func saveSmartFolder() async {
        guard let query = currentSearch else { return }
        let root = query.root ?? rootURL
        let roots = Array(Set([root.standardizedFileURL] + additionalSmartFolderRoots.map(\.standardizedFileURL)))
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        do {
            let definition = SmartFolderDefinition(
                name: smartFolderName,
                queryText: query.text,
                scope: query.scope,
                roots: roots,
                filters: tab.filters,
                searchContents: query.searchContents
            )
            try await SmartFolderStore.shared.save(definition)
            smartFolders = try await SmartFolderStore.shared.all()
            additionalSmartFolderRoots.removeAll()
            smartFolderError = nil
        } catch { smartFolderError = error.localizedDescription }
    }

    @MainActor
    private func preview(_ definition: SmartFolderDefinition) async {
        isResolving = true
        previewItems = []
        defer { isResolving = false }
        do {
            previewItems = try await SmartFolderResolver().resolve(definition, showHidden: window.showHidden)
        } catch { smartFolderError = error.localizedDescription }
    }

    @MainActor
    private func deleteSmartFolder(_ id: UUID) async {
        do {
            try await SmartFolderStore.shared.delete(id)
            smartFolders = try await SmartFolderStore.shared.all()
        } catch { smartFolderError = error.localizedDescription }
    }

    @MainActor
    private func chooseComparisonFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder to compare"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                comparisonFolder = url
                comparison = nil
                syncPlan = nil
                comparisonError = nil
            }
        }
    }

    @MainActor
    private func compareFolders() async {
        guard let comparisonFolder else { return }
        comparisonInProgress = true
        comparisonError = nil
        comparison = nil
        syncPlan = nil
        defer { comparisonInProgress = false }
        do {
            comparison = try await FolderComparisonService().compare(
                left: rootURL,
                right: comparisonFolder,
                includeContentHashes: hashContent
            )
        } catch { comparisonError = error.localizedDescription }
    }

    private func buildSyncPlan() {
        guard let comparison else { return }
        syncPlan = FolderComparisonService.synchronizationPlan(from: comparison, direction: syncDirection)
    }

    @MainActor
    private func applySynchronization() async {
        guard let plan = syncPlan else { return }
        do {
            let copied = try await Task.detached(priority: .utility) {
                try FolderComparisonService().apply(plan)
            }.value
            syncMessage = "Copied \(copied.count) item(s). Existing differing files were left untouched."
            comparison = nil
            syncPlan = nil
        } catch { syncMessage = "Synchronization stopped: \(error.localizedDescription)" }
    }

    @MainActor
    private func refreshHistory() async {
        do {
            history = try await OperationHistoryStore.shared.recentRecords()
        } catch {
            historyError = error.localizedDescription
        }
    }

    @MainActor
    private func saveProfile() async {
        let value = FolderViewProfile(
            folder: rootURL,
            viewMode: tab.viewMode,
            sortKey: tab.sortKey,
            sortAscending: tab.sortAscending,
            filters: tab.filters
        )
        do {
            try await ViewProfileStore.shared.save(value)
            profile = value
            profileMessage = "Saved for this folder."
        } catch { profileMessage = error.localizedDescription }
    }

    @MainActor
    private func restoreProfile() async {
        do {
            guard let saved = try await ViewProfileStore.shared.profile(for: rootURL) else {
                profile = nil
                return
            }
            tab.viewMode = saved.viewMode
            tab.sortKey = saved.sortKey
            tab.sortAscending = saved.sortAscending
            tab.filters = saved.filters
            profile = saved
            profileMessage = "Restored for this tab."
        } catch { profileMessage = error.localizedDescription }
    }

    @MainActor
    private func deleteProfile() async {
        do {
            try await ViewProfileStore.shared.delete(for: rootURL)
            profile = nil
            profileMessage = "Removed this folder's saved profile."
        } catch { profileMessage = error.localizedDescription }
    }
}
