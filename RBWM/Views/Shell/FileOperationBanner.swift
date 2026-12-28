import SwiftUI

struct ProcessActivityHub: View {
    @Bindable var operationCenter: FileOperationCenter
    let onManageRecovery: () -> Void

    @State private var isPresented = false
    @State private var history: [OperationHistoryRecord] = []
    @State private var historyError: String?

    private var activeProgress: FileOperationProgress? {
        guard let progress = operationCenter.progress else { return nil }
        switch progress.state {
        case .completed, .cancelled, .cancelledWithErrors, .completedWithErrors:
            return nil
        case .preparing, .running, .paused, .cancelling:
            return progress
        }
    }

    private var activityCount: Int {
        operationCenter.queuedCount + (activeProgress == nil ? 0 : 1)
    }

    private var recentHistory: [OperationHistoryRecord] {
        history.filter { $0.id != activeProgress?.id }
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.themeAccent)
                .frame(width: 36, height: 36)
                .background(Color.searchAddressBackground, in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if activityCount > 0 {
                    Text(activityCount.formatted())
                            .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(Color.themeAccent, in: Capsule())
                            .offset(x: 3, y: -3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Processes")
        .accessibilityValue(activityCount == 0 ? "No active processes" : "\(activityCount) active or queued")
        .accessibilityIdentifier("Processes")
        .help("View and manage current and recent file operations")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            processPanel
        }
        .task(id: isPresented) {
            guard isPresented else { return }
            while !Task.isCancelled {
                await refreshHistory()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: operationCenter.progress) { _, _ in
            guard isPresented else { return }
            Task { await refreshHistory() }
        }
    }

    private var processPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Processes")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Current work and recent file operations.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Text(history.count.formatted())
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.themeAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.themeAccent.opacity(0.11), in: Capsule())
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let activeProgress {
                        activeProcessCard(activeProgress)
                    }
                    if !operationCenter.queuedTitles.isEmpty {
                        queuedProcessesSection
                    }
                    if let historyError {
                        Label(historyError, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if recentHistory.isEmpty && activeProgress == nil && operationCenter.queuedTitles.isEmpty {
                        ContentUnavailableView(
                            "No Recent Processes",
                            systemImage: "checkmark.circle",
                            description: Text("Completed file operations will appear here.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 110)
                    } else if !recentHistory.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Recent activity")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.textSecondary)
                            ForEach(recentHistory) { record in
                                historyCard(record)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 380)

            Button {
                isPresented = false
                onManageRecovery()
            } label: {
                Label("Manage recovery and undo", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(
                        Color.themeAccent.opacity(0.13),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("processes.manageRecovery")
        }
        .padding(14)
        .frame(width: 380)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func activeProcessCard(_ progress: FileOperationProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(progress.title, systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(stateTitle(progress.state))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.themeAccent)
            }
            activeProgressSummary(progress)
            ProgressView(value: progress.fractionCompleted)
            if let currentItem = progress.currentItem {
                Text("Processing \(currentItem)…")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
            }
            activeProgressControls(progress)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.themeAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("processes.active")
    }

    @ViewBuilder
    private func activeProgressSummary(_ progress: FileOperationProgress) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(progress.completed) succeeded · \(progress.processed)/\(progress.total) processed")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(Color.textSecondary)
            if progress.bytesTotal > 0 {
                Text(
                    "\(ByteFormat.string(from: progress.bytesProcessed)) " +
                        "of \(ByteFormat.string(from: progress.bytesTotal))"
                )
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(Color.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func activeProgressControls(_ progress: FileOperationProgress) -> some View {
        HStack(spacing: 12) {
            if progress.state == .running || progress.state == .paused {
                Button(progress.state == .paused ? "Resume" : "Pause") {
                    if progress.state == .paused {
                        operationCenter.resumeCurrent()
                    } else {
                        operationCenter.pauseCurrent()
                    }
                }
                .buttonStyle(.borderless)
                Button("Cancel", role: .destructive) {
                    operationCenter.cancelCurrent()
                }
                .buttonStyle(.borderless)
            }
            if operationCenter.retryableFailedItemCount > 0 {
                Button("Retry \(operationCenter.retryableFailedItemCount) failed") {
                    operationCenter.retryFailedItems()
                }
                .buttonStyle(.borderless)
            }
        }
        .font(.system(size: 11, weight: .medium))
    }

    private var queuedProcessesSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Queued · \(operationCenter.queuedCount)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.textSecondary)
            ForEach(Array(operationCenter.queuedTitles.enumerated()), id: \.offset) { queued in
                Label(queued.element, systemImage: "clock")
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .padding(.vertical, 2)
            }
        }
    }

    private func historyCard(_ record: OperationHistoryRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: record.state == "Completed" ? "checkmark.circle" : "exclamationmark.circle")
                .foregroundStyle(record.state == "Completed" ? Color.themeAccent : Color.textSecondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(record.title)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(record.state)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                Text(
                    "\(record.completedItems) succeeded · " +
                        "\(record.processedItems)/\(record.totalItems) processed · " +
                        record.updatedAt.formatted(date: .abbreviated, time: .shortened)
                )
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(2)
            }
            Button {
                Task { await dismissRecord(record.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss \(record.title) from recent processes")
        }
        .padding(9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func refreshHistory() async {
        do {
            history = try await OperationHistoryStore.shared.recentRecords()
            historyError = nil
        } catch {
            historyError = "Process history is unavailable: \(error.localizedDescription)"
        }
    }

    private func dismissRecord(_ id: UUID) async {
        do {
            try await OperationHistoryStore.shared.dismiss(id)
            await refreshHistory()
        } catch {
            historyError = "Could not dismiss this process: \(error.localizedDescription)"
        }
    }

    private func stateTitle(_ state: FileOperationState) -> String {
        switch state {
        case .preparing: "Preparing"
        case .running: "Running"
        case .paused: "Paused"
        case .cancelling: "Stopping"
        case .completed: "Completed"
        case .cancelled: "Cancelled"
        case .cancelledWithErrors: "Stopped with errors"
        case .completedWithErrors: "Completed with errors"
        }
    }
}
