import SwiftUI

/// Options panel for Rama File Browser.
/// A clean, modern squircle panel: frosted material, hairline border,
/// soft shadow, and full-width rows with hover highlight.
struct OptionsPanel: View {
    @Binding var isShowing: Bool
    @Bindable var window: WindowModel
    @Bindable var tab: TabModel

    // Callbacks for actions
    let onUp: () -> Void
    let onHome: () -> Void
    let onRefresh: () -> Void
    let onNewFolder: () -> Void
    let onFindDuplicates: () -> Void
    let onOpenFolderInTerminal: () -> Void
    let openSearch: () -> Void
    let canScanForDuplicates: Bool
    let duplicateScanRunning: Bool
    let canSaveCurrentSearch: Bool
    let onSaveSearch: (String) -> Void

    @State private var savedSearchName = ""
    @State private var showingSaveSearchPrompt = false

    // MARK: - Layout constants

    private let panelWidth: CGFloat = 400
    private let panelRadius: CGFloat = 18   // outer squircle
    private let panelPadding: CGFloat = 6

    private var panelShape: RoundedRectangle {
        // `.continuous` is what gives the Apple "squircle" curve.
        RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
    }

    // MARK: - Helpers

    private func togglePanel(_ panel: RightPanel) {
        window.rightPanel = window.rightPanel == panel ? nil : panel
    }

    /// Standard row: runs the action, then closes the panel.
    private func row(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            isShowing = false
        } label: {
            PanelRowLabel(icon: icon, title: title)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FilterBar(tab: tab)
            LazyVGrid(columns: [
                GridItem(.flexible()),
                GridItem(.flexible())
            ], alignment: .leading, spacing: 8) {
                // Column 1
                row("sidebar.left", "Toggle Sidebar") { window.showSidebar.toggle() }
                row("slider.horizontal.3", "View Options") { window.showViewOptions.toggle() }
                SettingsLink {
                    PanelRowLabel(icon: "gearshape", title: "Settings")
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { isShowing = false })
                row("arrow.up", "Enclosing Folder", action: onUp)
                row("house", "Home", action: onHome)
                row("arrow.clockwise", "Refresh", action: onRefresh)
                row("folder.badge.plus", "New Folder", action: onNewFolder)
                if canScanForDuplicates {
                    Button {
                        onFindDuplicates()
                        isShowing = false
                    } label: {
                        PanelRowLabel(
                            icon: duplicateScanRunning ? "hourglass" : "doc.on.doc",
                            title: duplicateScanRunning ? "Scanning for Duplicates…" : "Find Duplicates"
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(duplicateScanRunning)
                }
                row("terminal", "Open Folder in Terminal", action: onOpenFolderInTerminal)
                row(window.showHidden ? "eye.slash" : "eye",
                    window.showHidden ? "Hide Hidden Files" : "Show Hidden Files") {
                    window.showHidden.toggle()
                }

                // Column 2
                if FeatureFlags.gitEnabled {
                    row("arrow.triangle.branch", "Git") { togglePanel(.git) }
                }
                row("info.circle", "Get Info") { togglePanel(.info) }
                if FeatureFlags.terminalEnabled {
                    row("rectangle.bottomhalf.inset.filled", "Terminal Drawer") { window.terminalOpen.toggle() }
                }
                row("bolt", "Quick Actions") { window.quickActionsOpen.toggle() }
                Menu {
                    Picker("View Mode", selection: $tab.viewMode) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
                        Label("List", systemImage: "list.bullet").tag(ViewMode.list)
                        Label("Columns", systemImage: "rectangle.split.3x1").tag(ViewMode.columns)
                    }
                    .pickerStyle(.inline)
                } label: {
                    PanelRowLabel(icon: "square.grid.2x2", title: "View Mode", showsChevron: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                Menu {
                    Picker("Sort by", selection: $tab.sortKey) {
                        ForEach(SortKey.allCases.filter { FeatureFlags.gitEnabled || $0 != .gitStatus }, id: \.self) { key in
                            Text(Self.title(for: key)).tag(key)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle("Ascending", isOn: $tab.sortAscending)
                } label: {
                    PanelRowLabel(icon: "arrow.up.arrow.down", title: "Sort", showsChevron: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                if FeatureFlags.searchEnabled {
                    row("magnifyingglass", "Search", action: openSearch)
                    if canSaveCurrentSearch {
                        Button {
                            savedSearchName = ""
                            showingSaveSearchPrompt = true
                        } label: {
                            PanelRowLabel(icon: "bookmark", title: "Save as Smart Folder")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(panelPadding)
        .frame(width: panelWidth)
        .background(Color(NSColor.windowBackgroundColor), in: panelShape)
        .overlay(panelShape.strokeBorder(Color.primary.opacity(0.3), lineWidth: 1))
        .clipShape(panelShape)
        .shadow(color: .black.opacity(0.4), radius: 20, x: 0, y: 8)
        .alert("Save Smart Folder", isPresented: $showingSaveSearchPrompt) {
            TextField("Name", text: $savedSearchName)
            Button("Save") {
                let name = savedSearchName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { onSaveSearch(name) }
                isShowing = false
            }
            Button("Cancel", role: .cancel) { isShowing = false }
        }
    }

    private static func title(for key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
        case .tags: "Tags"
        case .gitStatus: "Git Status"
        }
    }
}

// MARK: - Row label (icon + text, full-width hit area, squircle hover)

private struct PanelRowLabel: View {
    let icon: String
    let title: String
    var showsChevron = false

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering && isEnabled ? Color.primary.opacity(0.09) : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) // whole row clickable
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - Divider with side inset

private struct PanelDivider: View {
    var body: some View {
        Divider()
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }
}

#Preview {
    let tab = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    OptionsPanel(
        isShowing: .constant(true),
        window: WindowModel(initialTab: tab),
        tab: tab,
        onUp: {},
        onHome: {},
        onRefresh: {},
        onNewFolder: {},
        onFindDuplicates: {},
        onOpenFolderInTerminal: {},
        openSearch: {},
        canScanForDuplicates: true,
        duplicateScanRunning: false,
        canSaveCurrentSearch: true,
        onSaveSearch: { _ in }
    )
    .padding(30)
}
