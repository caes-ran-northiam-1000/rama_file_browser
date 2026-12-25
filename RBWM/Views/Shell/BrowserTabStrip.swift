import SwiftUI

/// Compact tab strip. Tabs remain independently navigable, closable and discoverable
/// without relying on keyboard shortcuts or hidden window state.
struct BrowserTabStrip: View {
    @Bindable var window: WindowModel
    let onNewTab: () -> Void
    let onClose: (TabModel.ID) -> Void
    let onReopen: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(window.tabs) { tab in
                        tabItem(tab)
                    }
                }
                .padding(.leading, 10)
            }
            .scrollIndicators(.hidden)

            if !window.recentlyClosed.isEmpty {
                Button(action: onReopen) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reopen closed tab")
                .help("Reopen the most recently closed tab")
            }

            Button(action: onNewTab) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New tab")
            .accessibilityIdentifier("New tab")
            .help("New tab")
            .padding(.trailing, 10)
        }
        .frame(height: 38)
        .background(Color.clear)
        .accessibilityIdentifier("tab.strip")
    }

    private func tabItem(_ tab: TabModel) -> some View {
        let selected = tab.id == window.selectedTabID
        return HStack(spacing: 3) {
            Button {
                window.selectTab(tab.id)
            } label: {
                Text(tab.location.displayName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 150, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open tab \(tab.location.displayName)")
            .accessibilityValue(selected ? "Selected" : "Not selected")
            .accessibilityIdentifier("tab.open.\(tab.id.uuidString)")

            Button {
                onClose(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(window.tabs.count <= 1)
            .accessibilityLabel("Close tab")
            .accessibilityIdentifier("Close tab")
            .help("Close \(tab.location.displayName)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(height: 28)
        .background(
            selected ? Color.cardSelected : Color.cardBackground,
            in: Capsule()
        )
        .contextMenu {
            Button("Move Tab Left") { window.moveTab(tab.id, by: -1) }
                .disabled(window.tabs.first?.id == tab.id)
            Button("Move Tab Right") { window.moveTab(tab.id, by: 1) }
                .disabled(window.tabs.last?.id == tab.id)
            Divider()
            Button("Close Tab") { onClose(tab.id) }
                .disabled(window.tabs.count <= 1)
        }
    }
}
