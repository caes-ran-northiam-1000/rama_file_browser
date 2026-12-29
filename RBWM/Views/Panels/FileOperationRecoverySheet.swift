import SwiftUI

/// Recovery UI exposes only allow-listed, explicitly resumable work and supported undo descriptors.
struct FileOperationRecoverySheet: View {
    let jobs: [DurableCopyJob]
    let undoEntries: [DurableUndoEntry]
    let onResume: (DurableCopyJob) -> Void
    let onDismissJob: (UUID) -> Void
    let onRevealSource: (DurableCopyItem) -> Void
    let onRevealDestination: (DurableCopyItem) -> Void
    let onApplyUndo: (DurableUndoEntry) -> Void
    let onDismissUndo: (UUID) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            if jobs.isEmpty && undoEntries.isEmpty {
                ContentUnavailableView(
                    "Nothing to Recover",
                    systemImage: "checkmark.circle",
                    description: Text("There are no interrupted copy batches or persistent undo actions.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !jobs.isEmpty {
                            copyJobsSection
                        }
                        if !undoEntries.isEmpty {
                            undoSection
                        }
                    }
                }
            }

            Divider()
            HStack {
                Text("Uncertain items are never replayed automatically. Recovered actions recheck bookmarks and filesystem identities.")
                    .rbwmFont(size: 12)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 620, minHeight: 500)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Operation Recovery")
                .rbwmFont(size: 22, weight: .semibold)
            Text("Continue safe pending copies or apply an undo action retained from a previous session.")
                .rbwmFont(size: 15)
                .foregroundStyle(.secondary)
        }
    }

    private var copyJobsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Interrupted copy batches")
                .rbwmFont(size: 17, weight: .semibold)
            ForEach(jobs) { job in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Copy batch", systemImage: "doc.on.doc")
                            .rbwmFont(size: 15, weight: .semibold)
                        Spacer()
                        Text(job.updatedAt.formatted(date: .abbreviated, time: .shortened))
                            .rbwmFont(size: 12)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 14) {
                        metric("Completed", value: job.completedCount)
                        metric("Pending", value: job.pendingCount)
                        metric("Needs review", value: job.needsReviewCount)
                    }
                    if job.needsReviewCount > 0 {
                        Label(
                            "\(job.needsReviewCount) item(s) need inspection. They will not be retried automatically.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .rbwmFont(size: 12)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(job.items.filter { $0.state == .needsReview || $0.state == .failed }) { item in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.displayName ?? "Selected item")
                                        .rbwmFont(size: 15, weight: .medium)
                                        .lineLimit(1)
                                    Text((item.reviewReason ?? .ambiguousOutcome).explanation)
                                        .rbwmFont(size: 12)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack(spacing: 12) {
                                        Button("Reveal source") { onRevealSource(item) }
                                            .buttonStyle(.borderless)
                                        Button("Reveal destination") { onRevealDestination(item) }
                                            .buttonStyle(.borderless)
                                    }
                                    .rbwmFont(size: 12)
                                }
                                .padding(.vertical, 5)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                    }
                    HStack {
                        Button("Resume \(job.pendingCount) pending") {
                            onResume(job)
                        }
                        .disabled(job.pendingCount == 0)
                        Button("Dismiss record", role: .destructive) {
                            onDismissJob(job.id)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(13)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var undoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Persistent undo journal")
                .rbwmFont(size: 17, weight: .semibold)
            ForEach(undoEntries) { entry in
                HStack(spacing: 12) {
                    Image(systemName: entry.direction == .undo ? "arrow.uturn.backward" : "arrow.uturn.forward")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.label)
                            .rbwmFont(size: 15, weight: .medium)
                        Text(entry.updatedAt.formatted(date: .abbreviated, time: .shortened))
                            .rbwmFont(size: 12)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if entry.effectiveExecutionState == .ready {
                        Button(entry.direction == .undo ? "Undo" : "Redo") {
                            onApplyUndo(entry)
                        }
                        .buttonStyle(.bordered)
                    } else if entry.effectiveExecutionState == .applying {
                        Label("In progress", systemImage: "arrow.triangle.2.circlepath")
                            .rbwmFont(size: 12)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .trailing, spacing: 6) {
                            Label("Review required", systemImage: "exclamationmark.triangle")
                                .rbwmFont(size: 12)
                                .foregroundStyle(.orange)
                            Button("Dismiss record", role: .destructive) {
                                onDismissUndo(entry.id)
                            }
                            .buttonStyle(.borderless)
                            .rbwmFont(size: 12)
                        }
                    }
                }
                .padding(11)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func metric(_ title: String, value: Int) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value.formatted()).fontWeight(.semibold).monospacedDigit()
        }
        .rbwmFont(size: 12)
    }
}
