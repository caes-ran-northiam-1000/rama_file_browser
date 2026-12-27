import SwiftUI

/// A compact tab-management popover with a card for every open tab.
struct BrowserTabSwitcher: View {
    @Bindable var window: WindowModel
    let onClose: (TabModel.ID) -> Void
    let onReopen: () -> Void
    let onNewTab: () -> Void
    var onDetach: ((TabModel.ID) -> Void)?

    @State private var isPresented = false
    @State private var hoveredTabID: TabModel.ID?

    private var selectedTab: TabModel {
        window.tabs.first(where: { $0.id == window.selectedTabID }) ?? window.tabs[0]
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.themeAccent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(selectedTab.location.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(window.tabs.count) open \(window.tabs.count == 1 ? "tab" : "tabs")")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color.searchAddressBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tab manager")
        .accessibilityValue("\(selectedTab.location.displayName), \(window.tabs.count) tabs")
        .accessibilityIdentifier("Tab switcher")
        .help("Switch tabs and manage this window's tabs")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            tabPanel
        }
    }

    private var tabPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your Tabs")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Switch, arrange, or open a tab in its own window.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Text(window.tabs.count.formatted())
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.themeAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.themeAccent.opacity(0.11), in: Capsule())
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 9)], spacing: 9) {
                    ForEach(window.tabs) { tab in
                        let index = window.tabs.firstIndex(where: { $0.id == tab.id }) ?? 0
                        tabCard(tab, index: index)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxHeight: 390)

            HStack(spacing: 8) {
                Button {
                    onNewTab()
                    isPresented = false
                } label: {
                    Label("New Tab", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Color.themeAccent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tabs.new")

                Button {
                    onReopen()
                    isPresented = false
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .frame(width: 36, height: 34)
                        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(window.recentlyClosed.isEmpty)
                .help("Reopen the most recently closed tab")
                .accessibilityLabel("Reopen closed tab")
                .accessibilityIdentifier("tabs.reopen")
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 390)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
    }

    private func tabCard(_ tab: TabModel, index: Int) -> some View {
        tabCardContent(tab, index: index)
            .contextMenu {
                tabCardMenu(tab, index: index)
            }
    }

    private func tabCardContent(_ tab: TabModel, index: Int) -> some View {
        let selected = tab.id == window.selectedTabID
        let hovered = hoveredTabID == tab.id
        let parentPath: String = {
            switch tab.location {
            case .folder(let url):
                (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            case .search(let query):
                query.root?.path ?? "Search"
            case .pinned:
                "Rama workspace"
            case .recents:
                "Recently opened"
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: symbol(for: tab.location))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.themeAccent : Color.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        (selected ? Color.themeAccent : Color.primary).opacity(selected ? 0.13 : 0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.themeAccent)
                        .accessibilityLabel("Selected tab")
                }
                Button {
                    onClose(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.055), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(window.tabs.count <= 1)
                .accessibilityLabel("Close \(tab.location.displayName)")
                .accessibilityIdentifier("tabs.close.\(tab.id.uuidString)")
            }

            Button {
                window.selectTab(tab.id)
                isPresented = false
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tab.location.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(parentPath)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open tab \(tab.location.displayName)")
            .accessibilityValue(selected ? "Selected" : "Not selected")
            .accessibilityIdentifier("tab.open.\(tab.id.uuidString)")

            HStack(spacing: 4) {
                Text("TAB \(index + 1)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if onDetach != nil {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                }
            }
        }
        .padding(10)
        .background(
            selected ? Color.cardSelected : (hovered ? Color.cardHover : Color.primary.opacity(0.025)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    selected ? Color.themeAccent.opacity(0.58) : Color.primary.opacity(0.07),
                    lineWidth: selected ? 1.2 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hoveredTabID = $0 ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID) }
        .rbwmAnimate(selected, using: RBWMMotion.selection)
    }

    @ViewBuilder
    private func tabCardMenu(_ tab: TabModel, index: Int) -> some View {
            Button("Activate Tab") {
                window.selectTab(tab.id)
                isPresented = false
            }
            Divider()
            Button("Move Tab Left") { window.moveTab(tab.id, by: -1) }
                .disabled(index == 0)
            Button("Move Tab Right") { window.moveTab(tab.id, by: 1) }
                .disabled(index == window.tabs.count - 1)
            if let onDetach {
                Divider()
                Button("Open in New Window", systemImage: "macwindow") {
                    onDetach(tab.id)
                }
            }
            Divider()
            Button("Close Other Tabs", role: .destructive) {
                let closing = window.tabs.filter { $0.id != tab.id }.map(\.id)
                closing.forEach(onClose)
            }
            .disabled(window.tabs.count <= 1)
            Button("Close Tabs to the Right", role: .destructive) {
                let closing = Array(window.tabs.dropFirst(index + 1)).map(\.id)
                closing.forEach(onClose)
            }
            .disabled(index >= window.tabs.count - 1)
            Button("Close Tab", role: .destructive) { onClose(tab.id) }
                .disabled(window.tabs.count <= 1)
    }

    private func symbol(for location: Location) -> String {
        switch location {
        case .folder: "folder.fill"
        case .search: "magnifyingglass"
        case .pinned: "pin.fill"
        case .recents: "clock.fill"
        }
    }
}

#if DEBUG
#Preview {
    let first = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    let window = WindowModel(initialTab: first)
    TabBar(
        toolbar: BrowserToolbar(
            tab: first,
            window: window,
            onOpenSearchWindow: { _ in },
            onNewTab: {},
            tabSwitcher: BrowserTabSwitcher(window: window, onClose: { _ in }, onReopen: {}, onNewTab: {}),
            optionsPanel: OptionsPanel(
                isShowing: .constant(true), window: window, tab: first,
                onUp: {}, onHome: {}, onRefresh: {}, onNewFolder: {},
                onOpenFolderInTerminal: {}, openSearch: {}
            ),
            canGoBack: false,
            canGoForward: false,
            onBack: {},
            onForward: {}
        )
    )
    .frame(width: 600)
}
#endif
