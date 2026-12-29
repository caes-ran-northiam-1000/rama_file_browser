import SwiftUI

struct DuplicateCleanupPanel: View {
    let rootURL: URL

    @State private var result: DuplicateScanResult?
    @State private var progress: DuplicateScanProgress?
    @State private var isScanning = false
    @State private var errorMessage: String?
    @State private var retentionPolicy = DuplicateRetentionPolicy.newest
    @State private var plan: DuplicateCleanupPlan?
    @State private var approvedRemovalURLs = Set<URL>()
    @State private var confirmCleanup = false
    @State private var cleanupMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Duplicate-file workspace").rbwmFont(size: 17, weight: .semibold)
                    Text("Exact SHA-256 matches only · symlinks and hard links are excluded")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Button(isScanning ? "Scanning…" : "Scan Folder", systemImage: "doc.on.doc") {
                    Task { await scan() }
                }
                .disabled(isScanning)
            }
            if isScanning {
                ProgressView()
                if let progress {
                    Text("\(progress.examinedFiles.formatted()) examined · \(progress.hashedFiles.formatted()) hashed · \(ByteFormat.string(from: progress.bytesRead)) read")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                } else {
                    Text("Indexing files and grouping matching sizes…")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                }
            }
            if let errorMessage {
                ContentUnavailableView("Duplicate scan failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            }
            if let result {
                HStack(spacing: 18) {
                    metric("Groups", result.groups.count.formatted())
                    metric("Duplicate files", result.duplicateFileCount.formatted())
                    metric("Reclaimable", ByteFormat.string(from: result.duplicateLogicalBytes))
                    metric("Examined", result.examinedFiles.formatted())
                }
                if result.wasTruncated {
                    Label("The scan reached the safety limit; results are partial.", systemImage: "exclamationmark.triangle")
                        .rbwmFont(size: 12).foregroundStyle(.orange)
                }
                if result.unreadableFiles > 0 {
                    Text("\(result.unreadableFiles.formatted()) files could not be read or changed during scanning.")
                        .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                }
                if result.groups.isEmpty {
                    ContentUnavailableView(
                        "No exact duplicates found",
                        systemImage: "checkmark.seal",
                        description: Text("Files are compared by content, not by name.")
                    )
                } else {
                    cleanupPlanner
                }
            } else if !isScanning {
                ContentUnavailableView(
                    "Find duplicate files",
                    systemImage: "doc.on.doc",
                    description: Text("Scan this folder to identify exact duplicates and prepare a reviewable cleanup plan.")
                )
            }
            if let cleanupMessage {
                Text(cleanupMessage).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .confirmationDialog(
            "Move the selected duplicates to the Bin?",
            isPresented: $confirmCleanup,
            titleVisibility: .visible
        ) {
            Button("Move " + approvedRemovalURLs.count.formatted() + " to Bin", role: .destructive) {
                Task { await applyCleanup() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            confirmationDialogContent()
        }
    }

    private var cleanupPlanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Keep", selection: $retentionPolicy) {
                    Text("Newest copy").tag(DuplicateRetentionPolicy.newest)
                    Text("Oldest copy").tag(DuplicateRetentionPolicy.oldest)
                    Text("Shortest path").tag(DuplicateRetentionPolicy.shortestPath)
                }
                .frame(width: 210)
                .onChange(of: retentionPolicy) { _, _ in buildPlan() }
                Button("Build Review Plan") { buildPlan() }
                Spacer()
                if let plan {
                    Text("\(approvedRemovalURLs.count)/\(plan.removalCount) selected")
                        .rbwmFont(size: 12).monospacedDigit()
                }
            }
            if let plan {
                HStack {
                    Text("Estimated reclaimable: \(ByteFormat.string(from: plan.estimatedReclaimedBytes))")
                        .rbwmFont(size: 12, weight: .medium)
                    Spacer()
                    Button("Move Selected to Bin…") { confirmCleanup = true }
                        .disabled(approvedRemovalURLs.isEmpty)
                }
                List {
                    ForEach(plan.groups) { group in
                        Section {
                            ForEach(group.removals, id: \.url) { removal in
                                Toggle(isOn: removalBinding(for: removal.url)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(removal.url.lastPathComponent).lineLimit(1)
                                        Text(removal.url.path)
                                            .rbwmFont(size: 11).foregroundStyle(Color.textSecondary).lineLimit(1)
                                        Text(ByteFormat.string(from: removal.expectedSize))
                                            .rbwmFont(size: 11).monospacedDigit().foregroundStyle(Color.textSecondary)
                                    }
                                }
                            }
                        } header: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Keep: \(group.keepURL.lastPathComponent)")
                                    .rbwmFont(size: 15, weight: .semibold)
                                Text(group.keepURL.path)
                                    .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            } else {
                ContentUnavailableView(
                    "Review cleanup candidates",
                    systemImage: "checklist",
                    description: Text("Build a plan to select which duplicate copies may be moved to the Bin. No files are selected automatically.")
                )
            }
        }
    }

    private func removalBinding(for url: URL) -> Binding<Bool> {
        Binding(
            get: { approvedRemovalURLs.contains(url) },
            set: { selected in
                if selected { approvedRemovalURLs.insert(url) } else { approvedRemovalURLs.remove(url) }
            }
        )
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            Text(value).rbwmFont(size: 17, weight: .semibold).monospacedDigit()
        }
    }

    @MainActor
    private func scan() async {
        result = nil
        plan = nil
        progress = nil
        approvedRemovalURLs.removeAll()
        cleanupMessage = nil
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }
        do {
            result = try await DuplicateFileService().scan(rootURL) { progress = $0 }
            buildPlan()
        } catch is CancellationError {
            // Closing the workspace cancels traversal and content hashing.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func buildPlan() {
        guard let result else { return }
        plan = DuplicateCleanupService.makePlan(from: result, retaining: retentionPolicy)
        approvedRemovalURLs.removeAll()
    }

    @MainActor
    private func applyCleanup() async {
        guard let plan, !approvedRemovalURLs.isEmpty else { return }
        let approved = approvedRemovalURLs
        let outcome = await Task.detached(priority: .utility) {
            DuplicateCleanupService.apply(plan, approvedRemovalURLs: approved)
        }.value
        cleanupMessage = "\(outcome.movedToBin.count) moved to Bin · \(outcome.skippedChanged.count) skipped because they changed · \(outcome.failures.count) failure(s)."
        approvedRemovalURLs.removeAll()
        self.plan = nil
        result = nil
    }

    private func presentCleanupConfirmation() {
        confirmCleanup = true
    }

    private func confirmationDialogContent() -> some View {
        Text(
            "Only explicitly selected duplicates will be moved to the Bin. The retained copy is never touched. " +
            "Each selected file is revalidated before the operation."
        )
    }
}
