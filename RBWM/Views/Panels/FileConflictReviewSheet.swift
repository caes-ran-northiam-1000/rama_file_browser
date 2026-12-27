import AppKit
import SwiftUI

private struct ConflictResolutionCounts {
    let keep: Int
    let skip: Int
    let replace: Int
    let merge: Int
}

/// A review-first surface for filesystem name conflicts. No mutations occur until Apply.
struct FileConflictReviewSheet: View {
    let plan: FileConflictPlan
    let allowsMerge: Bool
    let onCancel: () -> Void
    let onApply: ([String: FileConflictResolution]) -> Void

    @State private var resolutions: [String: FileConflictResolution] = [:]
    @State private var applyToRemaining = false
    @State private var commonResolution = FileConflictResolution.keepBoth

    private var availableResolutions: [FileConflictResolution] {
        [.keepBoth, .skip, .replace]
    }

    private var commonResolutions: [FileConflictResolution] {
        var values = availableResolutions
        let canMergeEveryConflict = allowsMerge && !plan.decisions.isEmpty
            && plan.decisions.allSatisfy { decision in
                isMergeableConflict(decision.conflict)
            }
        if canMergeEveryConflict {
            values.append(.mergeDirectories)
        }
        return values
    }

    private func isMergeableConflict(_ conflict: FileConflict) -> Bool {
        allowsMerge
            && conflict.sourceIsDirectory
            && conflict.destinationIsDirectory
            && FileConflictPlanner.isMergeableDirectory(conflict.source)
            && FileConflictPlanner.isMergeableDirectory(conflict.destination)
    }

    private func applyCommonResolution(_ resolution: FileConflictResolution) {
        for decision in plan.decisions {
            resolutions[decision.conflict.id] = resolution
        }
    }

    private var selectedCounts: ConflictResolutionCounts {
        let values = plan.decisions.map { resolutions[$0.conflict.id] ?? .keepBoth }
        return ConflictResolutionCounts(
            keep: values.filter { $0 == .keepBoth }.count,
            skip: values.filter { $0 == .skip }.count,
            replace: values.filter { $0 == .replace }.count,
            merge: values.filter { $0 == .mergeDirectories }.count
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            Toggle("Apply one decision to every conflict", isOn: $applyToRemaining)
                .toggleStyle(.switch)
                .onChange(of: applyToRemaining) { _, enabled in
                    if enabled { applyCommonResolution(commonResolution) }
                }

            if applyToRemaining {
                Picker("Apply to all", selection: $commonResolution) {
                    ForEach(commonResolutions, id: \.self) { resolution in
                        Text(label(for: resolution)).tag(resolution)
                    }
                }
                .onChange(of: commonResolution) { _, selected in
                    guard applyToRemaining else { return }
                    applyCommonResolution(selected)
                }
            }

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(plan.decisions, id: \.conflict.id) { decision in
                        conflictRow(decision)
                    }
                }
            }

            Divider()
            footer
        }
        .padding(20)
        .frame(minWidth: 660, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            for decision in plan.decisions {
                resolutions[decision.conflict.id] = decision.resolution
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Review name conflicts")
                .font(.title2.weight(.semibold))
            Text("Items with matching names already exist in the destination. Choose what RAMA should do before any files are changed.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                countLabel("Keep both", count: selectedCounts.keep)
                countLabel("Skip", count: selectedCounts.skip)
                countLabel("Replace", count: selectedCounts.replace)
                if allowsMerge {
                    countLabel("Merge", count: selectedCounts.merge)
                }
            }
            .padding(.top, 4)
        }
    }

    private func countLabel(_ title: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
        }
        .font(.caption)
    }

    private func conflictRow(_ decision: FileConflictDecision) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            conflictRowHeader(decision)
            conflictRowMetadata(decision)
            conflictResolutionNotice(decision)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func conflictRowHeader(_ decision: FileConflictDecision) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: decision.conflict.sourceIsDirectory ? "folder.fill" : "doc")
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(decision.conflict.source.lastPathComponent)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text("From: \(decision.conflict.source.deletingLastPathComponent().path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("Existing: \(decision.conflict.destination.path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            resolutionPicker(decision)
        }
    }

    private func resolutionPicker(_ decision: FileConflictDecision) -> some View {
        Picker(
            "Resolution",
            selection: Binding(
                get: { resolutions[decision.conflict.id] ?? .keepBoth },
                set: { resolutions[decision.conflict.id] = $0 }
            )
        ) {
            ForEach(availableResolutionsFor(decision), id: \.self) { resolution in
                Text(label(for: resolution)).tag(resolution)
            }
        }
        .labelsHidden()
        .frame(width: 205)
        .accessibilityLabel("Resolution for \(decision.conflict.source.lastPathComponent)")
    }

    private func conflictRowMetadata(_ decision: FileConflictDecision) -> some View {
        HStack(spacing: 14) {
            metadataLabel("Incoming", size: decision.conflict.sourceSize)
            metadataLabel("Existing", size: decision.conflict.destinationSize)
            if decision.conflict.sourceIsDirectory != decision.conflict.destinationIsDirectory {
                Label("Different item types", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.leading, 32)
    }

    @ViewBuilder
    private func conflictResolutionNotice(_ decision: FileConflictDecision) -> some View {
        if resolutions[decision.conflict.id] == .replace {
            Label("The existing item will be moved to the macOS Bin first.", systemImage: "archivebox")
                .font(.caption2)
                .foregroundStyle(.orange)
                .padding(.leading, 32)
        } else if resolutions[decision.conflict.id] == .mergeDirectories {
            Label("Matching folders will be merged. Nested name collisions will keep both copies.", systemImage: "arrow.triangle.merge")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 32)
        }
    }

    private func availableResolutionsFor(_ decision: FileConflictDecision) -> [FileConflictResolution] {
        var values = availableResolutions
        if isMergeableConflict(decision.conflict) {
            values.append(.mergeDirectories)
        }
        return values
    }

    private func metadataLabel(_ title: String, size: Int64?) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(size.map { ByteFormat.string(from: $0) } ?? "Size unavailable")
                .monospacedDigit()
        }
        .font(.caption2)
    }

    private func label(for resolution: FileConflictResolution) -> String {
        switch resolution {
        case .keepBoth: "Keep both"
        case .skip: "Skip"
        case .replace: "Replace existing"
        case .mergeDirectories: "Merge folders"
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Continue") {
                onApply(resolutions)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(resolutions.count != plan.decisions.count)
        }
    }
}
