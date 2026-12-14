import SwiftUI

/// Navigation controls and browser tools in the top bar.
struct TabBar: View {
    let toolbar: BrowserToolbar
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    let showSidebar: Bool
    let onToggleSidebar: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                toolbar
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 2) {
                    Button(action: onToggleSidebar) {
                        Image(systemName: "sidebar.left")
                            .foregroundStyle(showSidebar ? Color.textPrimary : Color.textSecondary)
                            .frame(width: 30, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle sidebar")
                    .help("Toggle sidebar")
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
                    .disabled(!canGoBack)
                    .accessibilityLabel("Back")
                    .help("Back")
                    Button(action: onForward) {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
                    .disabled(!canGoForward)
                    .accessibilityLabel("Forward")
                    .help("Forward")
                }
                .frame(width: min(110, max(96, geometry.size.width * 0.12)), alignment: .leading)
                .padding(.leading, 8)
                .zIndex(1)
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 60)
        .frame(maxWidth: .infinity)
    }
}

struct BrowserTabStrip: View {
    @Bindable var window: WindowModel
    let onClose: (TabModel.ID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(window.tabs) { tab in
                    HStack(spacing: 8) {
                        Button {
                            window.selectTab(tab.id)
                        } label: {
                            Text(tab.location.displayName)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 180, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            onClose(tab.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(window.tabs.count == 1)
                        .accessibilityLabel("Close \(tab.location.displayName)")
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 5)
                    .frame(height: 30)
                    .background(
                        tab.id == window.selectedTabID ? Color.cardSelected : Color.cardBackground,
                        in: Capsule()
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
        .scrollIndicators(.hidden)
        .frame(height: 40)
        .background(Color.clear)
    }
}

#if DEBUG
#Preview {
    let first = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    let window = WindowModel(initialTab: first)
    return TabBar(
        toolbar: BrowserToolbar(
            tab: first,
            window: window,
            onSearch: { _, _, _ in },
            toolbarSearchModel: .constant(nil)
        ),
        canGoBack: false,
        canGoForward: false,
        onBack: {},
        onForward: {},
        showSidebar: true,
        onToggleSidebar: {},
    )
    .frame(width: 600)
}
#endif
