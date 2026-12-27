import SwiftUI

/// Options panel for Rama File Browser.
/// A clean, modern squircle panel: frosted material, hairline border,
/// soft shadow, and full-width rows with hover highlight.
struct OptionsPanel: View {
    @Binding var isShowing: Bool
    @Bindable var window: WindowModel
    @Bindable var tab: TabModel
    @State private var savedWorkspaces: [BrowserWorkspace] = []
    @State private var workspaceName = "Workspace"
    @State private var isSaveWorkspacePresented = false
    @State private var workspaceError: String?
    @State private var isWorkspaceToolsPresented = false

    // Callbacks for actions
    let onUp: () -> Void
    let onHome: () -> Void
    let onRefresh: () -> Void
    let onNewFolder: () -> Void
    let onOpenFolderInTerminal: () -> Void
    let openSearch: () -> Void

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
                row(window.isDualPaneEnabled ? "rectangle.split.2x1" : "rectangle.split.2x1",
                    window.isDualPaneEnabled ? "Disable Dual Pane" : "Enable Dual Pane") {
                    window.setDualPaneEnabled(!window.isDualPaneEnabled)
                }
                row("square.grid.2x2", "Workspace Tools") { isWorkspaceToolsPresented = true }
                row("folder.badge.plus", "New Folder", action: onNewFolder)
                Menu {
                    Button("Save Current Workspace…") {
                        workspaceName = "Workspace"
                        isSaveWorkspacePresented = true
                    }
                    Divider()
                    if savedWorkspaces.isEmpty {
                        Text("No saved workspaces")
                            .foregroundStyle(.secondary)
                    } else {
                        Section("Restore") {
                            ForEach(savedWorkspaces) { workspace in
                                Button {
                                    window.restoreWorkspace(workspace)
                                    isShowing = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(workspace.name)
                                        Text("\(workspace.tabCount) tabs")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Section("Delete") {
                            ForEach(savedWorkspaces) { workspace in
                                Button(workspace.name, role: .destructive) {
                                    Task { await deleteWorkspace(workspace.id) }
                                }
                            }
                        }
                    }
                } label: {
                    PanelRowLabel(icon: "square.stack.3d.up", title: "Workspaces", showsChevron: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityIdentifier("options.workspaces")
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
                        Label("Gallery", systemImage: "rectangle.stack").tag(ViewMode.gallery)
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
                }
            }
        }
        .padding(panelPadding)
        .frame(width: panelWidth)
        .background(Color(NSColor.windowBackgroundColor), in: panelShape)
        .overlay(panelShape.strokeBorder(Color.primary.opacity(0.3), lineWidth: 1))
        .clipShape(panelShape)
        .shadow(color: .black.opacity(0.4), radius: 20, x: 0, y: 8)
        .accessibilityIdentifier("options.panel")
        .task { await refreshWorkspaces() }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmStoreWorkspacesChanged)) { _ in
            Task { await refreshWorkspaces() }
        }
        .sheet(isPresented: $isSaveWorkspacePresented) {
            WorkspaceNameSheet(name: $workspaceName) {
                Task { await saveWorkspace() }
            }
        }
        .sheet(isPresented: $isWorkspaceToolsPresented) {
            WorkspaceToolsSheet(tab: tab, window: window, rootURL: toolRootURL)
        }
        .alert("Workspace", isPresented: Binding(
            get: { workspaceError != nil },
            set: { if !$0 { workspaceError = nil } }
        )) {
            Button("OK", role: .cancel) { workspaceError = nil }
        } message: {
            Text(workspaceError ?? "")
        }
    }

    private func refreshWorkspaces() async {
        do {
            try await WorkspaceStore.shared.load()
            savedWorkspaces = await WorkspaceStore.shared.workspaces
        } catch {
            workspaceError = error.localizedDescription
        }
    }

    private func saveWorkspace() async {
        do {
            try await WorkspaceStore.shared.save(window.makeWorkspaceSnapshot(named: workspaceName))
            await refreshWorkspaces()
        } catch {
            workspaceError = error.localizedDescription
        }
    }

    private func deleteWorkspace(_ id: UUID) async {
        do {
            try await WorkspaceStore.shared.delete(id)
            await refreshWorkspaces()
        } catch {
            workspaceError = error.localizedDescription
        }
    }

    private var toolRootURL: URL {
        switch tab.location {
        case .folder(let url): url
        case .search(let query): query.root ?? FileManager.default.homeDirectoryForCurrentUser
        case .pinned, .recents: FileManager.default.homeDirectoryForCurrentUser
        }
    }

    private static func title(for key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
        case .gitStatus: "Git Status"
        }
    }
}

// MARK: - Row label (icon + text, full-width hit area, squircle hover)

private struct PanelRowLabel: View {
    let icon: String
    let title: String
    var showsChevron = false

    @Environment(\.rbwmFontFace) private var fontFace
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
                .font(MainFontCatalog.font(faceName: fontFace, size: 13))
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

private struct WorkspaceNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var name: String
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Workspace")
                .font(.title3.weight(.semibold))
            Text("Save the current tabs, their locations, view modes, sorting and filters.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("Workspace name", text: $name)
                .accessibilityIdentifier("workspace.name")
                .textFieldStyle(.roundedBorder)
                .onSubmit(performSave)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save", action: performSave)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func performSave() {
        onSave()
        dismiss()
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
        onOpenFolderInTerminal: {},
        openSearch: {}
    )
    .padding(30)
}
