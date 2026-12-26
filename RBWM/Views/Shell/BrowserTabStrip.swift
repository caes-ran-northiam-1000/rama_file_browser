import SwiftUI

/// A compact tab selector with close, reorder and recently-closed actions.
struct BrowserTabSwitcher: View {
    @Bindable var window: WindowModel
    let onClose: (TabModel.ID) -> Void
    let onReopen: () -> Void
    let onNewTab: () -> Void
    @State private var isPresented = false

    private var selectedTitle: String {
        window.tabs.first(where: { $0.id == window.selectedTabID })?.location.displayName ?? "Tabs"
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(selectedTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.themeAccent)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color.searchAddressBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tabs")
        .accessibilityValue(selectedTitle)
        .accessibilityIdentifier("Tab switcher")
        .help("Switch tabs")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            tabPanel
        }
    }

    private var tabPanel: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Tabs")
                    .font(.headline)
                Spacer()
                Text("\(window.tabs.count)")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(window.tabs) { tab in
                        tabRow(tab)
                    }
                }
            }
            .frame(height: min(300, max(42, CGFloat(window.tabs.count) * 42)))

            Divider()

            HStack {
                if !window.recentlyClosed.isEmpty {
                    Button(action: onReopen) {
                        Label("Reopen closed", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reopen closed tab")
                }
                Spacer()
                Button(action: onNewTab) {
                    Label("New tab", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New tab")
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        }
    }

    // swiftlint:disable:next function_body_length
    private func tabRow(_ tab: TabModel) -> some View {
        let selected = tab.id == window.selectedTabID
        return HStack(spacing: 6) {
            Button {
                window.selectTab(tab.id)
                isPresented = false
            } label: {
                HStack(spacing: 8) {
                    Text(tab.location.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.themeAccent)
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open tab \(tab.location.displayName)")
            .accessibilityValue(selected ? "Selected" : "Not selected")
            .accessibilityIdentifier("tab.open.\(tab.id.uuidString)")

            Button {
                onClose(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(window.tabs.count <= 1)
            .accessibilityLabel("Close tab")
            .accessibilityIdentifier("Close tab")
            .help("Close \(tab.location.displayName)")
        }
        .background(
            selected ? Color.cardSelected : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .rbwmAnimate(selected, using: RBWMMotion.selection)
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
