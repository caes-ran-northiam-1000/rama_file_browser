import AppKit
import SwiftUI

/// Built-in and user-defined actions for the current selection, plus local activity history.
struct QuickActionsPanel: View {
    let selectedURLs: [URL]
    let customActions: [QuickAction]
    let recentActivity: [ActivityEntry]
    let onClose: () -> Void
    let onOpenTerminal: () -> Void
    let onRunCustomAction: (QuickAction) -> Void
    let onBatchRename: () -> Void
    let onClearActivity: () -> Void
    @State private var isActivityHistoryPresented = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Quick Actions").rbwmFont(size: 17, weight: .semibold)
                    Spacer()
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close Quick Actions")
                }
                Text(selectedURLs.isEmpty ? "No items selected" : "\(selectedURLs.count) selected")
                    .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                Divider()
                action("Copy Paths", symbol: "doc.on.doc", disabled: selectedURLs.isEmpty) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(selectedURLs.map(\.path).joined(separator: "\n"), forType: .string)
                }
                action("Reveal in Finder", symbol: "folder", disabled: selectedURLs.isEmpty) {
                    NSWorkspace.shared.activateFileViewerSelecting(selectedURLs)
                }
                action("Open Selected", symbol: "arrow.up.right.square", disabled: selectedURLs.isEmpty) {
                    selectedURLs.forEach { NSWorkspace.shared.open($0) }
                }
                action("Batch Rename", symbol: "pencil.line", disabled: selectedURLs.count < 2, perform: onBatchRename)
                if FeatureFlags.terminalEnabled {
                    action("Open Terminal Here", symbol: "terminal", disabled: false, perform: onOpenTerminal)
                }
                if !customActions.isEmpty {
                    Divider()
                    Text("Custom Actions").rbwmFont(size: 12, weight: .semibold).foregroundStyle(.secondary)
                    ForEach(customActions) { customAction in
                        action(customAction.name, symbol: "play.fill", disabled: false) {
                            onRunCustomAction(customAction)
                        }
                    }
                }
                Divider()
                HStack {
                    Text("Recent Activity").rbwmFont(size: 12, weight: .semibold).foregroundStyle(.secondary)
                    Spacer()
                    Button("View All") { isActivityHistoryPresented = true }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("activity.openHistory")
                }
                if recentActivity.isEmpty {
                    Text("No activity recorded yet.")
                        .rbwmFont(size: 12)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(recentActivity.prefix(4)) { entry in
                        HStack(spacing: 6) {
                            Text(entry.kind.title).rbwmFont(size: 12, weight: .medium)
                            Text(entry.text).rbwmFont(size: 12).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .frame(width: 320, height: 410)
        .sheet(isPresented: $isActivityHistoryPresented) {
            ActivityHistoryView(entries: recentActivity, onClear: onClearActivity)
        }
    }

    private func action(_ title: String, symbol: String, disabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
    }
}

#if DEBUG
#Preview {
    QuickActionsPanel(selectedURLs: [], customActions: [], recentActivity: [],
                      onClose: {}, onOpenTerminal: {}, onRunCustomAction: { _ in }, onBatchRename: {}, onClearActivity: {})
}
#endif
