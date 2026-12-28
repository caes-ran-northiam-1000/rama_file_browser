import AppKit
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
    @State private var dropTargetTabID: TabModel.ID?
    @State private var pinnedTabSnapshots: [TabSnapshot] = []
    @State private var pinnedTabError: String?

    private let minimumTabCardWidth: CGFloat = 168
    private let tabCardSpacing: CGFloat = 9

    private var selectedTab: TabModel {
        window.activeTab
    }

    private var tabPanelWidth: CGFloat {
        let screenWidth = NSScreen.main?.visibleFrame.width ?? 1_024
        return min(740, max(320, screenWidth - 48))
    }

    private var tabGridColumns: [GridItem] {
        let gridWidth = tabPanelWidth - 28
        let columnCount = min(
            4,
            max(1, Int((gridWidth + tabCardSpacing) / (minimumTabCardWidth + tabCardSpacing)))
        )
        return Array(repeating: GridItem(.flexible(), spacing: tabCardSpacing), count: columnCount)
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
                VStack(alignment: .leading, spacing: 12) {
                    if !pinnedTabSnapshots.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("Pinned", systemImage: "pin.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.textSecondary)
                                Spacer()
                                if onDetach != nil {
                                    Button {
                                        openAllPinnedTabsInNewWindows()
                                    } label: {
                                        Label("Open All", systemImage: "macwindow")
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 5)
                                            .background(
                                                Color.themeAccent.opacity(0.1),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Open all pinned tabs in new windows")
                                    .accessibilityIdentifier("tabs.openAllPinned")
                                    .help("Open all pinned tabs in new windows")
                                }
                                Text("\(pinnedTabSnapshots.count)/\(PinnedTabStore.maximumPinnedTabs)")
                                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Color.textSecondary)
                            }
                            LazyVGrid(columns: tabGridColumns, spacing: tabCardSpacing) {
                                ForEach(pinnedTabSnapshots, id: \.id) { snapshot in
                                    pinnedTabCard(snapshot)
                                }
                            }
                        }
                        Divider()
                    }

                    LazyVGrid(columns: tabGridColumns, spacing: tabCardSpacing) {
                        ForEach(window.tabs) { tab in
                            let index = window.tabs.firstIndex(where: { $0.id == tab.id }) ?? 0
                            tabCard(tab, index: index)
                        }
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
        .frame(width: tabPanelWidth)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .task { await refreshPinnedTabs() }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStorePinnedTabsChanged)) { _ in
            Task { await refreshPinnedTabs() }
        }
        .alert("Pinned Tabs", isPresented: Binding(
            get: { pinnedTabError != nil },
            set: { if !$0 { pinnedTabError = nil } }
        )) {
            Button("OK", role: .cancel) { pinnedTabError = nil }
        } message: {
            Text(pinnedTabError ?? "")
        }
    }

    private func tabCard(_ tab: TabModel, index: Int) -> some View {
        tabCardContent(tab, index: index)
            .contextMenu {
                tabCardMenu(tab, index: index)
            }
            .draggable(tab.id.uuidString)
            .dropDestination(for: String.self) { payloads, _ in
                guard let payload = payloads.first,
                      let draggedTabID = UUID(uuidString: payload),
                      let destinationIndex = window.tabs.firstIndex(where: { $0.id == tab.id }) else {
                    return false
                }
                guard draggedTabID != tab.id else { return true }
                withAnimation(RBWMMotion.selection) {
                    window.moveTab(draggedTabID, to: destinationIndex)
                }
                return true
            } isTargeted: { isTargeted in
                if isTargeted {
                    dropTargetTabID = tab.id
                } else if dropTargetTabID == tab.id {
                    dropTargetTabID = nil
                }
            }
    }

    private func pinnedTabCard(_ snapshot: TabSnapshot) -> some View {
        let openTab = window.tabs.first { $0.id == snapshot.id }
        let selected = window.selectedTabID == snapshot.id
        return Button { openPinnedTab(snapshot) } label: {
            pinnedTabLabel(snapshot, openTab: openTab, isSelected: selected)
        }
        .buttonStyle(.plain)
        .contextMenu { pinnedTabMenu(snapshot, isOpen: openTab != nil) }
        .accessibilityLabel("Pinned tab \(snapshot.location.displayName)")
        .accessibilityIdentifier("tabs.pinned.\(snapshot.id.uuidString)")
        .rbwmSurfaceMotion()
    }

    private func pinnedTabLabel(
        _ snapshot: TabSnapshot,
        openTab: TabModel?,
        isSelected: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol(for: snapshot.location))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.themeAccent)
                .frame(width: 28, height: 28)
                .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.location.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(openTab == nil ? parentPath(for: snapshot.location) : "Open in this window")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: openTab == nil ? "pin.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? Color.themeAccent : Color.textSecondary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(isSelected ? Color.cardSelected : Color.primary.opacity(0.025),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.themeAccent.opacity(0.58) : Color.primary.opacity(0.07),
                    lineWidth: isSelected ? 1.2 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    @ViewBuilder
    private func pinnedTabMenu(_ snapshot: TabSnapshot, isOpen: Bool) -> some View {
        Button(isOpen ? "Activate Tab" : "Open in Current Window") { openPinnedTab(snapshot) }
        if onDetach != nil {
            Button("Open in New Window", systemImage: "macwindow") {
                openPinnedTabInNewWindow(snapshot)
            }
        }
        Divider()
        Button("Unpin Tab", systemImage: "pin.slash", role: .destructive) {
            setPinned(snapshot, isPinned: false)
        }
    }

    private func pinnedTabCardLabel(
        _ snapshot: TabSnapshot,
        openTab: TabModel?,
        isSelected: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol(for: snapshot.location))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.themeAccent)
                .frame(width: 28, height: 28)
                .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.location.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(openTab == nil ? parentPath(for: snapshot.location) : "Open in this window")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: openTab == nil ? "pin.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? Color.themeAccent : Color.textSecondary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(
            isSelected ? Color.cardSelected : Color.primary.opacity(0.025),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.themeAccent.opacity(0.58) : Color.primary.opacity(0.07),
                    lineWidth: isSelected ? 1.2 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func tabCardContent(_ tab: TabModel, index: Int) -> some View {
        let selected = tab.id == window.selectedTabID
        let hovered = hoveredTabID == tab.id
        let dropTarget = dropTargetTabID == tab.id
        let pinned = pinnedTabSnapshots.contains { $0.id == tab.id }
        let fill = tabCardFill(selected: selected, hovered: hovered, dropTarget: dropTarget)
        let border = selected || dropTarget
            ? Color.themeAccent.opacity(dropTarget ? 0.82 : 0.58)
            : Color.primary.opacity(0.07)
        return VStack(alignment: .leading, spacing: 8) {
            tabCardHeader(tab, selected: selected, pinned: pinned)
            tabCardTitle(tab)
            tabCardFooter(index: index)
        }
        .padding(10)
        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(border, lineWidth: selected || dropTarget ? 1.2 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hoveredTabID = $0 ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID) }
        .rbwmAnimate(selected, using: RBWMMotion.selection)
        .rbwmSurfaceMotion()
    }

    private func tabCardFill(selected: Bool, hovered: Bool, dropTarget: Bool) -> Color {
        if selected { return .cardSelected }
        if dropTarget { return Color.themeAccent.opacity(0.11) }
        if hovered { return .cardHover }
        return Color.primary.opacity(0.025)
    }

    private func tabCardHeader(_ tab: TabModel, selected: Bool, pinned: Bool) -> some View {
        HStack(spacing: 7) {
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
            Button { setPinned(tab.snapshot, isPinned: !pinned) } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(pinned ? Color.themeAccent : Color.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.055), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!pinned && pinnedTabSnapshots.count >= PinnedTabStore.maximumPinnedTabs)
            .accessibilityLabel(pinned ? "Unpin tab" : "Pin tab")
            .accessibilityIdentifier("tabs.pin.\(tab.id.uuidString)")
            .help("Pin or unpin this tab")
            Button { onClose(tab.id) } label: {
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
    }

    private func tabCardTitle(_ tab: TabModel) -> some View {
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
                Text(parentPath(for: tab.location))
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
        .accessibilityValue(tab.id == window.selectedTabID ? "Selected" : "Not selected")
        .accessibilityIdentifier("tab.open.\(tab.id.uuidString)")
    }

    private func tabCardFooter(index: Int) -> some View {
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

    private func tabCardFill(selected: Bool, hovered: Bool, isDropTarget: Bool) -> Color {
        if selected {
            return .cardSelected
        }
        if isDropTarget {
            return Color.themeAccent.opacity(0.11)
        }
        if hovered {
            return .cardHover
        }
        return Color.primary.opacity(0.025)
    }

    private func tabCardBorder(selected: Bool, isDropTarget: Bool) -> some View {
        let borderColor = selected || isDropTarget
            ? Color.themeAccent.opacity(isDropTarget ? 0.82 : 0.58)
            : Color.primary.opacity(0.07)
        let borderWidth: CGFloat = selected || isDropTarget ? 1.2 : 1
        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(borderColor, lineWidth: borderWidth)
    }

    private func tabCardHeader(_ tab: TabModel, selected: Bool, isPinned: Bool) -> some View {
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
            pinButton(tab, isPinned: isPinned)
            closeButton(tab)
        }
    }

    private func pinButton(_ tab: TabModel, isPinned: Bool) -> some View {
        Button {
            setPinned(tab.snapshot, isPinned: !isPinned)
        } label: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isPinned ? Color.themeAccent : Color.textSecondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.055), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isPinned && pinnedTabSnapshots.count >= PinnedTabStore.maximumPinnedTabs)
        .accessibilityLabel(isPinned ? "Unpin tab" : "Pin tab")
        .accessibilityIdentifier("tabs.pin.\(tab.id.uuidString)")
        .help(
            !isPinned && pinnedTabSnapshots.count >= PinnedTabStore.maximumPinnedTabs
                ? "You can pin up to 10 tabs"
                : (isPinned ? "Unpin tab" : "Pin tab")
        )
    }

    private func closeButton(_ tab: TabModel) -> some View {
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

    private func tabCardTitle(_ tab: TabModel, selected: Bool) -> some View {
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
                Text(parentPath(for: tab.location))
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
    }

    private func tabCardFooter(_ index: Int) -> some View {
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

    @ViewBuilder
    private func tabCardMenu(_ tab: TabModel, index: Int) -> some View {
            let isPinned = pinnedTabSnapshots.contains(where: { $0.id == tab.id })
            Button("Activate Tab") {
                window.selectTab(tab.id)
                isPresented = false
            }
            Button {
                setPinned(tab.snapshot, isPinned: !isPinned)
            } label: {
                Label(
                    isPinned ? "Unpin Tab" : "Pin Tab",
                    systemImage: isPinned ? "pin.slash" : "pin"
                )
            }
            .disabled(!isPinned && pinnedTabSnapshots.count >= PinnedTabStore.maximumPinnedTabs)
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

    private func parentPath(for location: Location) -> String {
        switch location {
        case .folder(let url):
            (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        case .search(let query):
            query.root?.path ?? "Search"
        case .pinned:
            "Rama workspace"
        case .recents:
            "Recently opened"
        }
    }

    private func openPinnedTab(_ snapshot: TabSnapshot) {
        if let existingTab = window.tabs.first(where: { $0.id == snapshot.id }) {
            window.selectTab(existingTab.id)
        } else {
            let tab = TabModel(snapshot: snapshot)
            window.tabs.append(tab)
            window.selectTab(tab.id)
        }
        isPresented = false
    }

    private func openPinnedTabInNewWindow(_ snapshot: TabSnapshot) {
        guard let onDetach else { return }
        if !window.tabs.contains(where: { $0.id == snapshot.id }) {
            window.tabs.append(TabModel(snapshot: snapshot))
        }
        onDetach(snapshot.id)
        isPresented = false
    }

    private func openAllPinnedTabsInNewWindows() {
        guard onDetach != nil else { return }
        for snapshot in pinnedTabSnapshots {
            openPinnedTabInNewWindow(snapshot)
        }
        isPresented = false
    }

    private func setPinned(_ snapshot: TabSnapshot, isPinned: Bool) {
        Task { @MainActor in
            do {
                pinnedTabSnapshots = try await PinnedTabStore.shared.setPinned(
                    snapshot,
                    isPinned: isPinned
                )
            } catch {
                pinnedTabError = error.localizedDescription
            }
        }
    }

    private func refreshPinnedTabs() async {
        do {
            let result = try await PinnedTabStore.shared.pinnedTabs()
            pinnedTabSnapshots = result.tabs
            if let notice = result.notice {
                pinnedTabError = notice
            }
        } catch {
            pinnedTabError = error.localizedDescription
        }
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
            processActivityHub: ProcessActivityHub(operationCenter: .shared, onManageRecovery: {}),
            optionsPanel: OptionsPanel(
                isShowing: .constant(true), window: window, tab: first,
                onUp: {}, onHome: {}, onRefresh: {}, onNewFolder: {},
                onOpenFolderInTerminal: {}, onOpenGit: {}, openSearch: {}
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
