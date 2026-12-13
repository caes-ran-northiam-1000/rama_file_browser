import SwiftUI

/// The tab strip and navigation controls above the sidebar.
struct TabBar: View {
    let tabs: [TabModel]
    let selectedID: TabModel.ID
    let gitStatus: GitStatus?
    let onSelect: (TabModel.ID) -> Void
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    let onNew: () -> Void
    let onClose: (TabModel.ID) -> Void
    let showSidebar: Bool
    let onToggleSidebar: () -> Void
    @Environment(\.rbwmTextScale) private var textScale
    @State private var hoveredTabID: TabModel.ID?

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onToggleSidebar) {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 4)
            .accessibilityLabel("Toggle sidebar")
            .help("Toggle sidebar")
            Button(action: onBack) {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .disabled(!canGoBack)
            .accessibilityLabel("Back")
            .help("Back")
            Button(action: onForward) {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .disabled(!canGoForward)
            .accessibilityLabel("Forward")
            .help("Forward")
            ForEach(tabs) { tab in
                tabButton(tab)
            }
            Button(action: onNew) {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 6)
            .accessibilityLabel("New tab")
            .help("New tab")
            Spacer(minLength: 8)
            if let gitStatus {
                HStack(spacing: 6) {
                    Circle()
                        .fill(gitColor(gitStatus.pillState))
                        .frame(width: 7, height: 7)
                    Text(gitStatus.branch ?? gitStatus.shortHead ?? "Detached HEAD")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    if gitStatus.ahead > 0 { Text("↑\(gitStatus.ahead)").font(.caption2) }
                    if gitStatus.behind > 0 { Text("↓\(gitStatus.behind)").font(.caption2) }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.cardBackground, in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Git \(gitStatus.branch ?? "detached HEAD"), \(gitStatus.entries.count) changes")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }

    private func gitColor(_ state: GitPillState) -> Color {
        switch state {
        case .clean: .green
        case .changes: .orange
        case .conflicts: .red
        }
    }

    private func tabButton(_ tab: TabModel) -> some View {
        let isSelected = tab.id == selectedID
        let isHovered = hoveredTabID == tab.id
        return HStack(spacing: 6) {
            Button { onClose(tab.id) } label: {
                Image(systemName: "xmark").font(.caption2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close tab")
            .opacity(isHovered ? 1 : 0)
            Text(tab.location.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 12 * textScale))
        .padding(.horizontal, 10)
        .frame(minWidth: Metrics.tabMinWidth, maxWidth: 200, minHeight: Metrics.tabHeight)
        .background(
            isSelected ? Color.cardSelected : isHovered ? Color.cardHover : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovered in
            hoveredTabID = hovered ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
        }
        .onTapGesture { onSelect(tab.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#if DEBUG
#Preview {
    let first = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    let second = TabModel(location: .recents, viewMode: .list)
    return TabBar(
        tabs: [first, second],
        selectedID: first.id,
        gitStatus: nil,
        onSelect: { _ in },
        canGoBack: false,
        canGoForward: true,
        onBack: {},
        onForward: {},
        onNew: {},
        onClose: { _ in },
        showSidebar: true,
        onToggleSidebar: {}
    )
    .frame(width: 600)
}
#endif
