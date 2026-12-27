import SwiftUI

struct FileOperationBanner: View {
    let progress: FileOperationProgress
    let queuedCount: Int
    let retryableFailedItemCount: Int
    let onTogglePause: () -> Void
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(progress.title).font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(progress.completed) succeeded · \(progress.processed)/\(progress.total) processed")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                }
                if progress.bytesTotal > 0 {
                    let elapsed = max(0.1, Date().timeIntervalSince(progress.startedAt))
                    let bytesPerSecond = Double(progress.bytesProcessed) / elapsed
                    let remaining = bytesPerSecond > 0
                        ? Double(max(0, progress.bytesTotal - progress.bytesProcessed)) / bytesPerSecond
                        : 0
                    Text("\(ByteFormat.string(from: progress.bytesProcessed)) of \(ByteFormat.string(from: progress.bytesTotal))" +
                         (bytesPerSecond > 0 ? " · \(ByteFormat.string(from: Int64(bytesPerSecond)))/s · about \(Int(remaining).formatted())s left" : ""))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                }
                if let currentItem = progress.currentItem {
                    Text("Processing \(currentItem)…")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                ProgressView(value: progress.fractionCompleted)
                if queuedCount > 0 {
                    Text("\(queuedCount) more operations queued")
                        .font(.caption2).foregroundStyle(Color.textSecondary)
                }
                if progress.state == .preparing {
                    Text("Estimating transfer size…")
                        .font(.caption2).foregroundStyle(Color.textSecondary)
                }
                if case .completedWithErrors(let message) = progress.state {
                    Text(message).font(.caption2).foregroundStyle(.red).lineLimit(2)
                } else if case .cancelledWithErrors(let message) = progress.state {
                    Text("Stopped after the current item. Completed items were kept.")
                        .font(.caption2).foregroundStyle(Color.textSecondary)
                    Text(message).font(.caption2).foregroundStyle(.red).lineLimit(2)
                } else if progress.state == .cancelled {
                    Text("Stopped after the current item. Completed items were kept.")
                        .font(.caption2).foregroundStyle(Color.textSecondary)
                } else if progress.state == .paused {
                    Text("Paused after the current item. Resume to continue, or cancel to keep completed work.")
                        .font(.caption2).foregroundStyle(Color.textSecondary)
                } else if progress.state == .cancelling {
                    Text("Stopping after the current item…")
                        .font(.caption2).foregroundStyle(Color.textSecondary)
                }
            }
            if progress.state == .preparing {
                ProgressView().controlSize(.small)
            } else if progress.state == .running || progress.state == .paused {
                Button(progress.state == .paused ? "Resume" : "Pause", systemImage: progress.state == .paused ? "play.fill" : "pause.fill", action: onTogglePause)
                    .buttonStyle(.borderless)
                Button("Cancel", action: onCancel).buttonStyle(.borderless)
            } else if progress.state == .cancelling {
                ProgressView().controlSize(.small)
            } else {
                if retryableFailedItemCount > 0 {
                    Button(
                        "Retry \(retryableFailedItemCount) failed",
                        systemImage: "arrow.clockwise",
                        action: onRetry
                    )
                    .buttonStyle(.borderless)
                }
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss operation status")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.cardBackground)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .rbwmAnimate(
            "\(progress.completed)|\(progress.processed)|\(progress.fractionCompleted)",
            using: RBWMMotion.selection
        )
    }
}
