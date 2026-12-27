import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Native preferences for browsing, appearance, terminal and local integrations.
struct SettingsView: View {
    @AppStorage("rbwm.appearance") private var appearance = AppAppearance.dark.rawValue
    @AppStorage("rbwm.defaultViewMode") private var defaultViewMode = ViewMode.grid.rawValue
    @AppStorage("rbwm.cardSize") private var cardSize = CardSizePreset.medium.rawValue
    @AppStorage("rbwm.cornerStyle") private var cornerStyle = CornerStyle.medium.rawValue
    @AppStorage("rbwm.textSize") private var textSize = TextSize.medium.rawValue
    @AppStorage("rbwm.mainFontFamily") private var mainFontFamily = MainFontCatalog.systemFamily
    @AppStorage("rbwm.mainFontFace") private var mainFontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @AppStorage("rbwm.commentsDisplayName") private var commentsDisplayName = NSUserName()
    @AppStorage("rbwm.gitPathOverride") private var gitPathOverride = ""
    @AppStorage("rbwm.git.diff.presentation") private var gitDiffPresentation = GitDiffPresentation.inline.rawValue
    @AppStorage("rbwm.git.diff.layout") private var gitDiffLayout = GitDiffLayout.unified.rawValue
    @AppStorage("rbwm.quickActionsJSON") private var quickActionsJSON = "[]"
    @State private var quickActions: [QuickAction] = []
    @State private var newActionName = ""
    @State private var newActionCommand = ""
    @State private var shortcutSearch = ""
    @State private var diagnosticsNotice: String?

    var body: some View {
        TabView {
            generalSettings
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }
            appearanceSettings
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
            shortcutsSettings
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
            if FeatureFlags.terminalEnabled {
                terminalSettings
                    .tabItem { Label("Terminal", systemImage: "terminal") }
            }
            if FeatureFlags.gitEnabled || FeatureFlags.commentsEnabled {
                integrationSettings
                    .tabItem {
                        Label(
                            FeatureFlags.gitEnabled ? "Integrations" : "Comments",
                            systemImage: "bubble.left"
                        )
                    }
            }
            quickActionSettings
                .tabItem { Label("Quick Actions", systemImage: "bolt") }
            infoSettings
                .tabItem { Label("Info", systemImage: "info.circle") }
        }
        .environment(\.rbwmFontFace, mainFontFace)
        .environment(\.font, MainFontCatalog.font(faceName: mainFontFace, size: 13))
        .tint(Color.themeAccent)
        .rbwmAppearance()
        .onAppear {
            loadQuickActions()
            normalizeMainFontFace()
        }
        .onChange(of: mainFontFamily) { _, _ in normalizeMainFontFace() }
        .onChange(of: quickActions) { _, _ in saveQuickActions() }
        .padding(16)
        .frame(width: 620, height: 540)
        .alert("Diagnostics Export", isPresented: Binding(
            get: { diagnosticsNotice != nil },
            set: { if !$0 { diagnosticsNotice = nil } }
        )) {
            Button("OK", role: .cancel) { diagnosticsNotice = nil }
        } message: {
            Text(diagnosticsNotice ?? "")
        }
    }

    private var generalSettings: some View {
        Form {
            Picker("Default view", selection: $defaultViewMode) {
                Text("Grid").tag(ViewMode.grid.rawValue)
                Text("List").tag(ViewMode.list.rawValue)
                Text("Columns").tag(ViewMode.columns.rawValue)
                Text("Gallery").tag(ViewMode.gallery.rawValue)
            }
            Toggle("Show hidden files", isOn: $showHidden)
            Text("RBWM stores preferences and local metadata in ~/Library/Application Support/RBWM. Your files remain in their original locations.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    private var visibleShortcutSections: [AppShortcutSection] {
        let query = shortcutSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ShortcutRegistry.sections }
        return ShortcutRegistry.sections.compactMap { section in
            let matches = section.shortcuts.filter { shortcut in
                shortcut.action.localizedCaseInsensitiveContains(query)
                    || shortcut.displayCombination.localizedCaseInsensitiveContains(query)
                    || shortcut.combination.localizedCaseInsensitiveContains(query)
            }
            return matches.isEmpty ? nil : AppShortcutSection(title: section.title, shortcuts: matches)
        }
    }

    private var shortcutsSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Keyboard shortcuts").font(.title3.weight(.semibold))
                    Text(
                        "Shortcuts are active while a browser window is focused. File commands act on the current selection. " +
                        "Undo and Redo use the focused window's native Undo Manager, including reversible file moves and copies."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                TextField("Search actions or key combinations", text: $shortcutSearch)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settings.shortcuts.search")
                if visibleShortcutSections.isEmpty {
                    ContentUnavailableView(
                        "No matching shortcuts",
                        systemImage: "keyboard",
                        description: Text("Try another action name or key combination.")
                    )
                }
                ForEach(visibleShortcutSections) { section in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(section.title)
                            .font(.headline)
                            .foregroundStyle(Color.textSecondary)
                        ForEach(section.shortcuts, id: \.action) { shortcut in
                            HStack(spacing: 12) {
                                Text(shortcut.action)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(shortcut.displayCombination)
                                    .font(.system(.body, design: .monospaced).weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        Color.primary.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .accessibilityLabel("\(shortcut.action), \(shortcut.displayCombination)")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    Divider()
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("settings.shortcuts")
    }

    private var infoSettings: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.system(size: 42))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Rama File Browser")
                .font(.title2.weight(.semibold))
            Text("Version \(appVersion) (\(appBuild))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("A native, local-first macOS file browser.")
                    .font(.headline)
                Text("Browse and organize files with Grid, List, Columns and Gallery views, search, filters, favorites and pinned items.")
                Text("Your files stay in their original locations. Preferences and browser metadata are stored locally; the app does not run background telemetry.")
                Text("Requires macOS 27 or later.")
                Button(action: exportDiagnostics) {
                    Label("Export Diagnostics…", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("settings.diagnostics.export")
                Text(
                    "The JSON report includes app/OS versions, architecture, memory and aggregate local counts. " +
                    "It excludes file paths, filenames, search terms, comments, credentials and file contents."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
    }

    private var appearanceSettings: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            Picker("Icon size", selection: $cardSize) {
                Text("Small").tag(CardSizePreset.small.rawValue)
                Text("Medium").tag(CardSizePreset.medium.rawValue)
                Text("Large").tag(CardSizePreset.large.rawValue)
            }
            Picker("Selection highlight corners", selection: $cornerStyle) {
                Text("Small").tag(CornerStyle.small.rawValue)
                Text("Medium").tag(CornerStyle.medium.rawValue)
                Text("Large").tag(CornerStyle.large.rawValue)
                Text("Extra Large").tag(CornerStyle.extraLarge.rawValue)
            }
            Picker("Text size", selection: $textSize) {
                Text("Small").tag(TextSize.small.rawValue)
                Text("Medium").tag(TextSize.medium.rawValue)
                Text("Large").tag(TextSize.large.rawValue)
            }
            Picker("Main font", selection: $mainFontFamily) {
                Text(MainFontCatalog.systemFamily).tag(MainFontCatalog.systemFamily)
                ForEach(MainFontCatalog.availableFamilies, id: \.self) { family in
                    Text(family).tag(family)
                }
            }
            .accessibilityIdentifier("settings.mainFontFamily")
            Picker("Font variant", selection: $mainFontFace) {
                ForEach(MainFontCatalog.faces(for: mainFontFamily)) { face in
                    Text(face.displayName).tag(face.postScriptName)
                }
            }
            .accessibilityIdentifier("settings.mainFontFace")
            Text("The quick brown fox jumps over the lazy dog")
                .font(MainFontCatalog.font(faceName: mainFontFace, size: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
    }

    private func normalizeMainFontFace() {
        let faces = MainFontCatalog.faces(for: mainFontFamily)
        guard !faces.isEmpty else {
            mainFontFamily = MainFontCatalog.systemFamily
            mainFontFace = MainFontCatalog.systemRegularFace
            return
        }
        guard !faces.contains(where: { $0.postScriptName == mainFontFace }) else { return }
        mainFontFace = faces.first {
            $0.displayName.localizedCaseInsensitiveContains("regular")
        }?.postScriptName ?? faces[0].postScriptName
    }

    private var terminalSettings: some View {
        Form {
            Text(
                "The terminal starts in the active folder when opened. It does not auto-type directory changes " +
                "into a running shell, editor or other foreground program; use cd to change folders."
            )
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("The terminal runs a local shell through a pseudo-terminal. Commands execute with your macOS user permissions.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    private var integrationSettings: some View {
        Form {
            if FeatureFlags.gitEnabled {
                Section("Git Diff Viewer") {
                    Picker("Open changed files", selection: $gitDiffPresentation) {
                        Text(GitDiffPresentation.inline.title).tag(GitDiffPresentation.inline.rawValue)
                        Text(GitDiffPresentation.window.title).tag(GitDiffPresentation.window.rawValue)
                    }
                    .pickerStyle(.segmented)
                    Text("Choose whether a changed file opens inside the Git panel or in a separate resizable window.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if gitDiffPresentation == GitDiffPresentation.window.rawValue {
                        Picker("Default window layout", selection: $gitDiffLayout) {
                            Text(GitDiffLayout.unified.title).tag(GitDiffLayout.unified.rawValue)
                            Text(GitDiffLayout.sideBySide.title).tag(GitDiffLayout.sideBySide.rawValue)
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            GitHubConnectionSettings()
            Divider()
            TextField("Comments display name", text: $commentsDisplayName)
                .textFieldStyle(.roundedBorder)
            TextField("Git executable path (optional)", text: $gitPathOverride)
                .textFieldStyle(.roundedBorder)
                .help("Leave blank to auto-detect Git. An explicit executable path takes priority.")
                .onChange(of: gitPathOverride) { _, _ in
                    NotificationCenter.default.post(name: .rbwmGitSettingsChanged, object: nil)
                }
            Text("Leave the Git path blank to use macOS developer tools or a standard Homebrew installation.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(
                "Comments are stored in this Mac's private Application Support data. " +
                "They follow the folder's filesystem identity and are not embedded in or synced with the folder."
            )
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    private var quickActionSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "Custom commands run locally as your macOS user. They can access your files and account. " +
                "Selected paths are provided in RBWM_SELECTED_PATHS (one per line) and RBWM_SELECTED_PATHS_JSON (a JSON array). Only add commands you trust."
            )
                .font(.footnote)
                .foregroundStyle(.secondary)
            List {
                ForEach(quickActions) { action in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(action.name).font(.headline)
                            Spacer()
                            Button("Remove", role: .destructive) {
                                quickActions.removeAll { $0.id == action.id }
                            }
                            .buttonStyle(.borderless)
                        }
                        Text(action.command).font(.system(.caption, design: .monospaced)).lineLimit(2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
            .frame(minHeight: 100)
            Divider()
            TextField("Action name", text: $newActionName)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $newActionCommand)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 70, maxHeight: 100)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
            HStack {
                Spacer()
                Button("Add Action") { addQuickAction() }
                    .disabled(newActionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || newActionCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
    }

    private func loadQuickActions() {
        guard let data = quickActionsJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([QuickAction].self, from: data) else {
            quickActions = []
            return
        }
        quickActions = decoded
    }

    private func saveQuickActions() {
        guard let data = try? JSONEncoder().encode(quickActions),
              let encoded = String(data: data, encoding: .utf8) else { return }
        quickActionsJSON = encoded
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = DiagnosticsExportService.suggestedFileName()
        panel.title = "Export Privacy-Safe Diagnostics"
        panel.message = "Choose where to save the aggregate diagnostics JSON report."
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        Task {
            do {
                _ = try await DiagnosticsExportService().export(to: destination)
                diagnosticsNotice = "The diagnostics report was saved."
            } catch {
                diagnosticsNotice = "The diagnostics report could not be saved: \(error.localizedDescription)"
            }
        }
    }

    private func addQuickAction() {
        let name = newActionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = newActionCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !command.isEmpty else { return }
        quickActions.append(QuickAction(id: UUID(), name: name, command: command))
        newActionName = ""
        newActionCommand = ""
    }
}

#Preview {
    SettingsView()
}
