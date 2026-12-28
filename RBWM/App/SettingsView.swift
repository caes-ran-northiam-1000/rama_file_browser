import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum SettingsDestination: String, CaseIterable, Identifiable {
    case general
    case appearance
    case git
    case shortcuts
    case quickActions
    case terminal
    case about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .git: "Git & GitHub"
        case .shortcuts: "Shortcuts"
        case .quickActions: "Quick Actions"
        case .terminal: "Terminal"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .appearance: "paintpalette"
        case .git: "arrow.triangle.branch"
        case .shortcuts: "keyboard"
        case .quickActions: "bolt"
        case .terminal: "terminal"
        case .about: "info.circle"
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Set the way Rama opens and presents your files."
        case .appearance: "Shape the visual language, typography and browsing density."
        case .git: "Choose your Git workspace and connect GitHub."
        case .shortcuts: "Find the fastest route to everyday commands."
        case .quickActions: "Create trusted local commands for your selected files."
        case .terminal: "Review how local shell sessions behave."
        case .about: "Product guide, capabilities, privacy and support boundaries."
        }
    }
}

struct SettingsView: View {
    @AppStorage("rbwm.appearance") private var appearance = AppAppearance.dark.rawValue
    @AppStorage("rbwm.defaultViewMode") private var defaultViewMode = ViewMode.grid.rawValue
    @AppStorage("rbwm.cardSize") private var cardSize = CardSizePreset.medium.rawValue
    @AppStorage("rbwm.cornerStyle") private var cornerStyle = CornerStyle.medium.rawValue
    @AppStorage("rbwm.textSize") private var textSize = TextSize.medium.rawValue
    @AppStorage("rbwm.mainFontFamily") private var mainFontFamily = MainFontCatalog.systemFamily
    @AppStorage("rbwm.mainFontFace") private var mainFontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.showHidden") private var showHidden = false
    @AppStorage("rbwm.search.mode") private var searchMode = SearchMode.external.rawValue
    @AppStorage("rbwm.commentsDisplayName") private var commentsDisplayName = NSUserName()
    @AppStorage("rbwm.gitPathOverride") private var gitPathOverride = ""
    @AppStorage("rbwm.git.presentation") private var gitPresentation = GitWorkspacePresentation.inline.rawValue
    @AppStorage("rbwm.git.diff.presentation") private var gitDiffPresentation = GitDiffPresentation.inline.rawValue
    @AppStorage("rbwm.git.diff.layout") private var gitDiffLayout = GitDiffLayout.unified.rawValue
    @AppStorage("rbwm.quickActionsJSON") private var quickActionsJSON = "[]"

    @State private var selectedSection: SettingsDestination? = .general
    @State private var quickActions: [QuickAction] = []
    @State private var newActionName = ""
    @State private var newActionCommand = ""
    @State private var shortcutSearch = ""
    @State private var diagnosticsNotice: String?

    private var visibleSections: [SettingsDestination] {
        SettingsDestination.allCases.filter { $0 != .terminal || FeatureFlags.terminalEnabled }
    }

    private var resolvedSection: SettingsDestination {
        selectedSection ?? .general
    }

    var body: some View {
        NavigationSplitView {
            settingsSidebar
        } detail: {
            settingsDetail(for: resolvedSection)
        }
        .navigationSplitViewStyle(.balanced)
        .environment(\.rbwmFontFace, mainFontFace)
        .environment(\.font, MainFontCatalog.font(faceName: mainFontFace, size: 13))
        .tint(Color.themeAccent)
        .rbwmAppearance()
        .frame(minWidth: 900, minHeight: 660)
        .onAppear {
            loadQuickActions()
            normalizeMainFontFace()
        }
        .onChange(of: mainFontFamily) { _, _ in normalizeMainFontFace() }
        .onChange(of: quickActions) { _, _ in saveQuickActions() }
        .alert("Diagnostics Export", isPresented: Binding(
            get: { diagnosticsNotice != nil },
            set: { if !$0 { diagnosticsNotice = nil } }
        )) {
            Button("OK", role: .cancel) { diagnosticsNotice = nil }
        } message: {
            Text(diagnosticsNotice ?? "")
        }
    }

    private var settingsSidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.themeAccent)
                    .frame(width: 38, height: 38)
                    .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rama")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("Preferences")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .padding(.horizontal, 5)
            List(selection: $selectedSection) {
                Section("WORKSPACE") {
                    ForEach(visibleSections.filter { [.general, .appearance, .git].contains($0) }) { section in
                        settingsNavigationRow(section)
                    }
                }
                Section("PRODUCTIVITY") {
                    ForEach(visibleSections.filter { [.shortcuts, .quickActions, .terminal].contains($0) }) { section in
                        settingsNavigationRow(section)
                    }
                }
                Section("RAMA") {
                    settingsNavigationRow(.about)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .background(Color.sidePanelBackground)
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 250)
    }

    private func settingsNavigationRow(_ section: SettingsDestination) -> some View {
        Button {
            selectedSection = section
        } label: {
            Label(section.title, systemImage: section.symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tag(section as SettingsDestination?)
        .accessibilityIdentifier("settings.nav.\(section.rawValue)")
    }

    private func settingsDetail(for section: SettingsDestination) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                SettingsSectionHeader(title: section.title, subtitle: section.subtitle)
                sectionContent(section)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 26)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color.canvasBackground)
        .navigationTitle(section.title)
        .accessibilityIdentifier("settings.detail.\(section.rawValue)")
        .rbwmAnimate(section, using: RBWMMotion.navigation)
    }

    @ViewBuilder
    private func sectionContent(_ section: SettingsDestination) -> some View {
        switch section {
        case .general:
            generalSettings
        case .appearance:
            appearanceSettings
        case .git:
            gitSettings
        case .shortcuts:
            shortcutsSettings
        case .quickActions:
            quickActionSettings
        case .terminal:
            terminalSettings
        case .about:
            aboutSettings
        }
    }

    private var generalSettings: some View {
        SettingsCard("Browsing defaults", subtitle: "Choose the starting view and what appears in every folder.", symbol: "folder") {
            SettingsRow("Default folder layout", description: "Used when opening a folder for the first time.") {
                Picker("Default view", selection: $defaultViewMode) {
                    Text("Grid").tag(ViewMode.grid.rawValue)
                    Text("List").tag(ViewMode.list.rawValue)
                    Text("Columns").tag(ViewMode.columns.rawValue)
                    Text("Gallery").tag(ViewMode.gallery.rawValue)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 310)
                .accessibilityIdentifier("settings.defaultView")
            }
            Divider().overlay(Color.primary.opacity(0.05))
            SettingsRow("Show hidden files", description: "Include dotfiles and other hidden filesystem items in folder views.") {
                Toggle("Show hidden files", isOn: $showHidden)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("settings.showHidden")
            }
            Divider().overlay(Color.primary.opacity(0.05))
            Label {
                Text("Preferences and local metadata are stored in your Application Support folder. Your files remain in their original locations.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textSecondary)
            } icon: {
                Image(systemName: "lock.shield")
                    .foregroundStyle(Color.themeAccent)
            }
        }
        SettingsCard("Search experience", subtitle: "Choose where file searches open from the toolbar and Command–F.", symbol: "magnifyingglass") {
            SettingsRow("Search mode", description: "Change this at any time; the active browser updates immediately.") {
                Picker("Search mode", selection: $searchMode) {
                    ForEach(SearchMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
                .accessibilityIdentifier("settings.searchMode")
            }
            Text(SearchMode(rawValue: searchMode)?.explanation ?? SearchMode.external.explanation)
                .font(.system(size: 11))
                .foregroundStyle(Color.textSecondary)
                .rbwmAnimate(searchMode, using: RBWMMotion.disclosure)
        }
    }

    private var appearanceSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard("Appearance", subtitle: "Keep the interface comfortable in different environments.", symbol: "circle.lefthalf.filled") {
                SettingsRow("Color scheme", description: "Choose a fixed look or follow macOS.") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
            }
            SettingsCard("Browsing density", subtitle: "Tune the scale and rhythm of file cards.", symbol: "square.grid.2x2") {
                SettingsRow("Icon size") {
                    Picker("Icon size", selection: $cardSize) {
                        Text("Small").tag(CardSizePreset.small.rawValue)
                        Text("Medium").tag(CardSizePreset.medium.rawValue)
                        Text("Large").tag(CardSizePreset.large.rawValue)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                Divider().overlay(Color.primary.opacity(0.05))
                SettingsRow("Selection corners") {
                    Picker("Selection highlight corners", selection: $cornerStyle) {
                        Text("Small").tag(CornerStyle.small.rawValue)
                        Text("Medium").tag(CornerStyle.medium.rawValue)
                        Text("Large").tag(CornerStyle.large.rawValue)
                        Text("Extra Large").tag(CornerStyle.extraLarge.rawValue)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                Divider().overlay(Color.primary.opacity(0.05))
                SettingsRow("Interface text size") {
                    Picker("Text size", selection: $textSize) {
                        Text("Small").tag(TextSize.small.rawValue)
                        Text("Medium").tag(TextSize.medium.rawValue)
                        Text("Large").tag(TextSize.large.rawValue)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }
            SettingsCard("Typography", subtitle: "Choose a typeface and preview it before continuing.", symbol: "textformat") {
                SettingsRow("Font family") {
                    Picker("Main font", selection: $mainFontFamily) {
                        Text(MainFontCatalog.systemFamily).tag(MainFontCatalog.systemFamily)
                        ForEach(MainFontCatalog.availableFamilies, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .accessibilityIdentifier("settings.mainFontFamily")
                }
                Divider().overlay(Color.primary.opacity(0.05))
                SettingsRow("Font variant") {
                    Picker("Font variant", selection: $mainFontFace) {
                        ForEach(MainFontCatalog.faces(for: mainFontFamily)) { face in
                            Text(face.displayName).tag(face.postScriptName)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .accessibilityIdentifier("settings.mainFontFace")
                }
                Text("The quick brown fox jumps over the lazy dog")
                    .font(MainFontCatalog.font(faceName: mainFontFace, size: 16))
                    .foregroundStyle(Color.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 11))
            }
        }
    }

    private var gitSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard("Git workspace", subtitle: "Choose whether repository work lives beside your files or in its own full window.", symbol: "arrow.triangle.branch") {
                Picker("Git workspace presentation", selection: $gitPresentation) {
                    ForEach(GitWorkspacePresentation.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.git.presentation")
                Text(GitWorkspacePresentation(rawValue: gitPresentation)?.explanation ?? GitWorkspacePresentation.inline.explanation)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textSecondary)
                    .rbwmAnimate(gitPresentation, using: RBWMMotion.disclosure)
            }
            SettingsCard("Diff viewer", subtitle: "Choose how changed files open and how patches are compared.", symbol: "arrow.left.arrow.right") {
                SettingsRow("Open changed files") {
                    Picker("Open changed files", selection: $gitDiffPresentation) {
                        Text(GitDiffPresentation.inline.title).tag(GitDiffPresentation.inline.rawValue)
                        Text(GitDiffPresentation.window.title).tag(GitDiffPresentation.window.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 225)
                }
                if gitDiffPresentation == GitDiffPresentation.window.rawValue {
                    Divider().overlay(Color.primary.opacity(0.05))
                    SettingsRow("Default diff layout") {
                        Picker("Default window layout", selection: $gitDiffLayout) {
                            Text(GitDiffLayout.unified.title).tag(GitDiffLayout.unified.rawValue)
                            Text(GitDiffLayout.sideBySide.title).tag(GitDiffLayout.sideBySide.rawValue)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 225)
                    }
                }
                Text("Inline diffs stay in the Git inspector. Independent diffs open in a resizable window.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
            }
            SettingsCard("GitHub account", subtitle: "Use your existing Device Flow connection for public GitHub repositories and HTTPS remotes.", symbol: "person.crop.circle") {
                GitHubConnectionSettings()
            }
            SettingsCard("Local Git configuration", subtitle: "Control the Git executable and the display name used for local comments.", symbol: "gearshape.2") {
                SettingsRow("Git executable", description: "Leave blank to use macOS developer tools or a standard Homebrew installation.") {
                    TextField("Auto-detect", text: $gitPathOverride)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                        .accessibilityIdentifier("settings.git.path")
                        .onChange(of: gitPathOverride) { _, _ in
                            NotificationCenter.default.post(name: .rbwmGitSettingsChanged, object: nil)
                        }
                }
                Divider().overlay(Color.primary.opacity(0.05))
                SettingsRow("Comments display name", description: "Shown as the author of local comments stored on this Mac.") {
                    TextField("Display name", text: $commentsDisplayName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                }
                Text("Comments remain in the private Application Support store. They are not embedded in or synced with browsed folders.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
            }
        }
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
        SettingsCard(
            "Keyboard shortcuts",
            subtitle: "Shortcuts are active while a browser window is focused. "
                + "File commands act on the current selection; Undo and Redo use the focused window's native Undo Manager.",
            symbol: "keyboard"
        ) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary)
                TextField("Search actions or key combinations", text: $shortcutSearch)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("settings.shortcuts.search")
            }
            .padding(10)
            .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 10))
            if visibleShortcutSections.isEmpty {
                ContentUnavailableView(
                    "No matching shortcuts",
                    systemImage: "keyboard",
                    description: Text("Try another action name or key combination.")
                )
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ForEach(visibleShortcutSections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.7)
                            .foregroundStyle(Color.themeAccent)
                        ForEach(section.shortcuts, id: \.action) { shortcut in
                            HStack(spacing: 12) {
                                Text(shortcut.action)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(shortcut.displayCombination)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                                    .accessibilityLabel("\(shortcut.action), \(shortcut.displayCombination)")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.vertical, 4)
                    Divider().overlay(Color.primary.opacity(0.05))
                }
            }
        }
        .accessibilityIdentifier("settings.shortcuts")
    }

    private var quickActionSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard("Your commands", subtitle: "Custom commands run locally as your macOS user and can access your files. Only add commands you trust.", symbol: "terminal") {
                if quickActions.isEmpty {
                    ContentUnavailableView(
                        "No custom actions",
                        systemImage: "bolt",
                        description: Text("Add a command below to make it available from Quick Actions.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ForEach(quickActions) { action in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(action.name).font(.system(size: 12, weight: .semibold))
                                Text(action.command)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Color.textSecondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button("Remove", role: .destructive) {
                                withAnimation(RBWMMotion.disclosure) {
                                    quickActions.removeAll { $0.id == action.id }
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 5)
                        Divider().overlay(Color.primary.opacity(0.05))
                    }
                }
                Text("Selected paths are provided through RBWM_SELECTED_PATHS (one per line) and RBWM_SELECTED_PATHS_JSON (a JSON array).")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
            }
            SettingsCard("Add an action", subtitle: "Give the command a clear name so it is easy to recognize.", symbol: "plus.circle") {
                TextField("Action name", text: $newActionName)
                    .textFieldStyle(.roundedBorder)
                TextEditor(text: $newActionCommand)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(minHeight: 90, maxHeight: 120)
                    .scrollContentBackground(.hidden)
                    .padding(7)
                    .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("settings.quickAction.command")
                HStack {
                    Spacer()
                    Button {
                        withAnimation(RBWMMotion.feedback) { addQuickAction() }
                    } label: {
                        Label("Add Quick Action", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newActionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || newActionCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var terminalSettings: some View {
        SettingsCard("Local terminal", subtitle: "The terminal starts in the active folder and runs with your macOS user permissions.", symbol: "terminal") {
            Label("The terminal does not auto-type directory changes into a running shell or foreground program. Use cd to change folders.", systemImage: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Color.textSecondary)
        }
    }

    private var aboutSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(
                "Rama File Browser",
                subtitle: "A native, local-first workspace for browsing, finding and managing files on your Mac.",
                symbol: "folder.fill"
            ) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Version \(appVersion)")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Build \(appBuild) · Requires macOS 27 or later")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.textSecondary)
                    }
                    Spacer()
                    Text("RAMA")
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .tracking(1.5)
                        .foregroundStyle(Color.themeAccent)
                }
                Divider().overlay(Color.primary.opacity(0.05))
            }
            SettingsCard(
                "Browse and organize",
                subtitle: "Move between folders and windows without losing your place.",
                symbol: "square.grid.2x2"
            ) {
                productInfoRow(
                    "Flexible views",
                    detail: "Choose Grid, List, Columns or Gallery. Sort and filter items, inspect metadata, "
                        + "use Quick Look, and adjust card size, typography and folder colors."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Tabs and panes",
                    detail: "Keep separate locations in tabs, browse two folders side by side, "
                        + "and save named workspaces that restore tab and pane state."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Navigation",
                    detail: "Use mounted volumes, built-in locations, Recents, favorites and pinned tabs. "
                        + "Drag items into folders, favorites and the other pane."
                )
            }
            SettingsCard(
                "Search and understand",
                subtitle: "Find files locally and inspect what is taking space.",
                symbol: "magnifyingglass"
            ) {
                productInfoRow(
                    "Search",
                    detail: "Search the current folder, subfolders or this Mac. Use filters, facets, recent queries "
                        + "and saved Smart Folders; whole-Mac search uses Spotlight."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Workspace Tools",
                    detail: "Compare folders, review storage usage and duplicate candidates, "
                        + "plan copy-only syncs, and browse remote files over read-only SFTP."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Item details",
                    detail: "Get Info shows available file and filesystem metadata. Folder analysis can summarize "
                        + "types, large files and exact-content duplicate candidates."
                )
            }
            SettingsCard(
                "Manage files with safeguards",
                subtitle: "Operations are explicit, reviewable and designed to preserve recoverability.",
                symbol: "arrow.left.arrow.right"
            ) {
                productInfoRow(
                    "Everyday actions",
                    detail: "Create, rename, batch-rename, duplicate, compress, copy, move and send items to the macOS Bin. "
                        + "Finder tags, Share, Open With and Reveal in Finder are available from item actions."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Transfer review",
                    detail: "Name conflicts can be reviewed as Keep both, Skip, Replace or—when compatible—"
                        + "merge ordinary folders. Progress and cancellation are available for queued operations."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Undo and recovery",
                    detail: "Supported operations can be undone and redone. Operation Recovery helps inspect "
                        + "interrupted work; ambiguous transfers are reviewed rather than replayed automatically."
                )
            }
            SettingsCard(
                "Git and connected services",
                subtitle: "Local repository work stays in your control; network actions are deliberate.",
                symbol: "arrow.triangle.branch"
            ) {
                productInfoRow(
                    "Git workspace",
                    detail: "Review changes, stage files, commit, inspect history and manage branches. "
                        + "Git is available inline or in a standalone workspace, with diff layout preferences."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "GitHub",
                    detail: "Optional Device Flow connects GitHub for HTTPS authentication and My Repo’s "
                        + "public-repository listing and supported metadata actions. Private-repository access is not requested."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "External actions",
                    detail: "Pull and Push require explicit actions. The toolbar opens Terminal.app "
                        + "in the active folder; the embedded terminal drawer is not enabled."
                )
            }
            SettingsCard(
                "Privacy and local data",
                subtitle: "Your folders remain on your Mac unless you choose an operation or integration that contacts another service.",
                symbol: "lock.shield"
            ) {
                productInfoRow(
                    "Local by default",
                    detail: "Preferences, sessions, favorites, comments and activity are stored locally. "
                        + "The app has no background telemetry. Metadata inspection does not read document contents."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Search and activity",
                    detail: "Content search reads only supported local text files; Spotlight search runs on this Mac. "
                        + "Local activity history is bounded and can contain paths and action details."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Diagnostics",
                    detail: "The optional diagnostics export contains app/OS details and aggregate counts, "
                        + "not file paths, names, search terms, comments, credentials or document contents."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Credentials and Quick Actions",
                    detail: "The optional GitHub token is stored in Keychain. Custom Quick Actions "
                        + "are user-authored and run with your macOS account permissions."
                )
            }
            SettingsCard(
                "Requirements and distribution",
                subtitle: "Know the supported platform and current product boundaries.",
                symbol: "info.circle"
            ) {
                productInfoRow(
                    "Supported system",
                    detail: "Requires macOS 27 or later. Some metadata fields depend on filesystem and permissions."
                )
                Divider().overlay(Color.primary.opacity(0.05))
                productInfoRow(
                    "Distribution",
                    detail: "This build is not configured for App Store distribution, App Sandbox or Hardened Runtime. "
                        + "Release archives are ad-hoc signed and not notarized; macOS may require approval before opening."
                )
            }
            SettingsCard("Diagnostics", subtitle: "Export a privacy-safe report to help investigate issues.", symbol: "stethoscope") {
                Button(action: exportDiagnostics) {
                    Label("Export Diagnostics…", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("settings.diagnostics.export")
                Text(
                    "The JSON report includes app/OS versions, architecture, memory and aggregate local counts. "
                        + "It excludes file paths, names, search terms, comments, credentials and file contents."
                )
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
            }
        }
    }

    private func productInfoRow(_ title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.themeAccent)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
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
