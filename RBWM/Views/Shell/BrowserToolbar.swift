import AppKit
import SwiftUI

/// Navigation, view, sort, search and panel controls.
struct BrowserToolbar: View {
    @Bindable var tab: TabModel
    @Bindable var window: WindowModel
    let onOpenSearchWindow: (Bool) -> Void
    let onNewTab: () -> Void
    let tabSwitcher: BrowserTabSwitcher
    let processActivityHub: ProcessActivityHub
    let optionsPanel: OptionsPanel
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    var gitStatus: GitStatus?
    @AppStorage("rbwm.git.presentation") private var gitWorkspacePresentation = GitWorkspacePresentation.inline.rawValue
    @Environment(\.openWindow) private var openWindow
    @State private var addressText = ""
    @State private var isEditingAddress = false
    @State private var addressError = false
    @State private var didCopyAddress = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @FocusState private var addressFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 8) {
                drawerPill
                navigationPill
                if window.showPathBar {
                    addressBar
                        .frame(width: addressBarWidth(for: geometry.size.width, address: displayAddress))
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                        .rbwmAnimate(
                            addressBarWidth(for: geometry.size.width, address: displayAddress),
                            using: RBWMMotion.panel
                        )
                }
                tabSwitcher
                    .frame(width: tabSwitcherWidth(for: geometry.size.width))
                processActivityHub
                Spacer(minLength: 4)
                toolbarActions
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rbwmAnimate(window.showPathBar, using: RBWMMotion.panel)
        }
        .frame(height: 56)
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusSearch)) { _ in
            onOpenSearchWindow(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusNaturalSearch)) { _ in
            onOpenSearchWindow(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .rbwmFocusGoToFolder)) { notification in
            guard let requestedTabID = notification.object as? UUID, requestedTabID == tab.id else { return }
            window.showPathBar = true
            addressText = displayAddress
            isEditingAddress = true
            addressFocused = true
        }
        .onAppear { updateAddressField() }
        .onChange(of: tab.location) { _, _ in updateAddressField() }
    }

    private var drawerPill: some View {
        Button {
            window.showSidebar.toggle()
        } label: {
            Image(systemName: "sidebar.left")
                .foregroundStyle(window.showSidebar ? Color.textPrimary : Color.textSecondary)
                .frame(width: 36, height: 36)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background(Color.searchAddressBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        .accessibilityLabel("Toggle sidebar")
        .accessibilityIdentifier("Toggle sidebar")
        .help("Toggle sidebar")
    }

    private var toolbarActions: some View {
        HStack(spacing: 8) {
            Button(action: onNewTab) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New tab")
            .accessibilityIdentifier("New tab")
            .help("New tab")

            searchButton
            if let gitStatus {
                GitStatusPill(status: gitStatus) {
                    if GitWorkspacePresentation(rawValue: gitWorkspacePresentation) == .standalone {
                        openWindow(value: GitWorkspaceWindow(root: gitStatus.root))
                    } else {
                        window.rightPanel = window.rightPanel == .git ? nil : .git
                    }
                }
            }
            Button {
                window.showingOptionsPanel.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .rotationEffect(.degrees(90))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More options")
            .accessibilityIdentifier("more.options")
            .popover(isPresented: $window.showingOptionsPanel, arrowEdge: .bottom) {
                optionsPanel
            }
        }
    }

    private func addressBarWidth(for width: CGFloat, address: String) -> CGFloat {
        let baseWidth = min(420, max(180, width * 0.28))
        let fixedToolbarWidth = gitStatus == nil ? CGFloat(160) : 290
        let availableWidth = max(
            baseWidth,
            width - 24 - 40 - 36 - 70 - tabSwitcherWidth(for: width) - fixedToolbarWidth - 4
        )
        let measuredAddressWidth = (address as NSString).size(
            withAttributes: [.font: NSFont.systemFont(ofSize: 13)]
        ).width
        let copyButtonWidth: CGFloat = didCopyAddress ? 76 : 70
        let requiredWidth = measuredAddressWidth + copyButtonWidth + 58
        guard requiredWidth > baseWidth else { return baseWidth }
        return min(560, availableWidth, requiredWidth)
    }

    private func tabSwitcherWidth(for width: CGFloat) -> CGFloat {
        min(210, max(140, width * 0.17))
    }

    private var navigationPill: some View {
        HStack(spacing: 0) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoBack)
            .accessibilityLabel("Back")
            .help("Back")

            Button(action: onForward) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
            .accessibilityLabel("Forward")
            .help("Forward")
        }
        .padding(.horizontal, 3)
        .background(Color.searchAddressBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
    }

    private var addressBar: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                if addressError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                        .padding(.leading, 10)
                }
                if isEditingAddress {
                    TextField("Address", text: $addressText)
                        .transition(.opacity)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .padding(.leading, 24)
                        .padding(.trailing, 6)
                        .focused($addressFocused)
                        .focusedValue(\.isTextInputFocused, addressFocused ? true : nil)
                        .onSubmit {
                            validateAndNavigate()
                        }
                } else {
                    Text(displayAddress)
                        .foregroundStyle(addressError ? .red : .textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.leading)
                        .padding(.leading, 24)
                        .padding(.trailing, 6)
                        .onTapGesture {
                            isEditingAddress = true
                            addressFocused = true
                        }
                }
            }
            .frame(maxWidth: .infinity)
            .rbwmAnimate(isEditingAddress, using: RBWMMotion.disclosure)
            Button(action: copyAddress) {
                Label(didCopyAddress ? "Copied" : "Copy path", systemImage: didCopyAddress ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .medium))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .rbwmAnimate(didCopyAddress, using: RBWMMotion.feedback)
            .accessibilityLabel(didCopyAddress ? "Path copied" : "Copy path")
            .accessibilityIdentifier("address.copy")
            .help(didCopyAddress ? "Path copied" : "Copy path")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            addressError ? Color.red.opacity(0.1) : Color.searchAddressBackground,
            in: Capsule()
        )
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        .onChange(of: addressFocused) { _, focused in
            if !focused {
                isEditingAddress = false
                validateAndNavigate()
            }
        }
    }

    private var displayAddress: String {
        switch tab.location {
        case .folder(let url):
            return url.path
        case .pinned:
            return "/pinned"
        case .recents:
            return "/recents"
        case .search(let query):
            return "/search/\(query.text)"
        }
    }

    private func copyAddress() {
        let value = isEditingAddress
            ? addressText.trimmingCharacters(in: .whitespacesAndNewlines)
            : displayAddress
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else { return }
        withAnimation(RBWMMotion.feedback) {
            didCopyAddress = true
        }
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(1.4))
            } catch {
                return
            }
            withAnimation(RBWMMotion.feedback) {
                didCopyAddress = false
            }
        }
    }

    private func bundledIcon(_ name: String) -> Image {
        let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Icons")
            ?? Bundle.main.url(forResource: name, withExtension: "svg")
        if let url, let image = NSImage(contentsOf: url) {
            image.isTemplate = true
            return Image(nsImage: image)
        }
        return Image(systemName: name == "search" ? "magnifyingglass" : "doc.on.doc")
    }

    private func updateAddressField() {
        addressText = displayAddress
        addressError = false
    }

    private enum PathKind: Sendable { case folder, file, missing }

    private func validateAndNavigate() {
        let trimmed = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addressError = true
            return
        }

        // The existence check touches the disk, which can stall on network volumes, so it runs off the main actor.
        Task {
            let kind = await Task.detached(priority: .userInitiated) { () -> PathKind in
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDirectory) else { return .missing }
                return isDirectory.boolValue ? .folder : .file
            }.value

            switch kind {
            case .folder:
                tab.navigate(to: .folder(URL(fileURLWithPath: trimmed)))
                addressError = false
            case .file:
                addressError = true
            case .missing:
                if trimmed == "/recents" {
                    tab.navigate(to: .recents)
                    addressError = false
                } else if trimmed == "/pinned" {
                    tab.navigate(to: .pinned)
                    addressError = false
                } else {
                    addressError = true
                }
            }

            if addressError {
                addressText = "address not found"
            } else {
                updateAddressField()
            }
        }
    }

    private var searchButton: some View {
        Button {
            onOpenSearchWindow(false)
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search files")
        .help("Open Search window")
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

private struct GitStatusPill: View {
    let status: GitStatus
    let onSelect: () -> Void

    private var branchTitle: String {
        status.branch ?? status.shortHead.map { String($0.prefix(8)) } ?? "Detached"
    }

    private var stateColor: Color {
        switch status.pillState {
        case .clean: .green
        case .changes: .orange
        case .conflicts: .red
        }
    }

    private var summary: String {
        var parts = ["Git branch \(branchTitle)"]
        if !status.entries.isEmpty { parts.append("\(status.entries.count) local changes") }
        if status.ahead > 0 { parts.append("\(status.ahead) outgoing") }
        if status.behind > 0 { parts.append("\(status.behind) incoming") }
        if status.pillState == .conflicts { parts.append("conflicts present") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 6, height: 6)
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 10, weight: .medium))
                Text(branchTitle)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if status.ahead > 0 || status.behind > 0 {
                    Text("↑\(status.ahead) ↓\(status.behind)")
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Color.searchAddressBackground, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .rbwmAnimate("\(branchTitle)|\(status.ahead)|\(status.behind)|\(status.entries.count)", using: RBWMMotion.feedback)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("git.status.pill")
        .help(summary)
    }
}

#if DEBUG
#Preview {
    let tab = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    let window = WindowModel(initialTab: tab)
    BrowserToolbar(
        tab: tab,
        window: window,
        onOpenSearchWindow: { _ in },
        onNewTab: {},
        tabSwitcher: BrowserTabSwitcher(window: window, onClose: { _ in }, onReopen: {}, onNewTab: {}),
        processActivityHub: ProcessActivityHub(operationCenter: .shared, onManageRecovery: {}),
        optionsPanel: OptionsPanel(
            isShowing: .constant(true),
            window: window,
            tab: tab,
            onUp: {},
            onHome: {},
            onRefresh: {},
            onNewFolder: {},
            onOpenFolderInTerminal: {},
            onOpenGit: {},
            openSearch: {}
        ),
        canGoBack: false,
        canGoForward: false,
        onBack: {},
        onForward: {}
    )
    .frame(width: 1200)
}
#endif
