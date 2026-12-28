import SwiftUI

/// Compact query and scope controls used when search replaces the browser's content area.
struct InlineSearchBar<ScopePicker: View, ContentToggle: View, HistoryMenu: View>: View {
    @Binding private var query: String
    @FocusState.Binding private var fieldFocused: Bool
    let fontFace: String
    let prompt: String
    let statusText: String
    let isSearching: Bool
    let onSubmit: () -> Void
    let onMoveSelection: (Int) -> KeyPress.Result
    let onClose: () -> Void
    private let scopePicker: ScopePicker
    private let contentSearchToggle: ContentToggle
    private let recentSearchesMenu: HistoryMenu

    init(
        query: Binding<String>,
        fieldFocused: FocusState<Bool>.Binding,
        fontFace: String,
        prompt: String,
        statusText: String,
        isSearching: Bool,
        onSubmit: @escaping () -> Void,
        onMoveSelection: @escaping (Int) -> KeyPress.Result,
        onClose: @escaping () -> Void,
        @ViewBuilder scopePicker: () -> ScopePicker,
        @ViewBuilder contentSearchToggle: () -> ContentToggle,
        @ViewBuilder recentSearchesMenu: () -> HistoryMenu
    ) {
        _query = query
        _fieldFocused = fieldFocused
        self.fontFace = fontFace
        self.prompt = prompt
        self.statusText = statusText
        self.isSearching = isSearching
        self.onSubmit = onSubmit
        self.onMoveSelection = onMoveSelection
        self.onClose = onClose
        self.scopePicker = scopePicker()
        self.contentSearchToggle = contentSearchToggle()
        self.recentSearchesMenu = recentSearchesMenu()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.textSecondary)
                TextField("Search in this folder", text: $query, prompt: Text(prompt))
                    .textFieldStyle(.plain)
                    .font(MainFontCatalog.font(faceName: fontFace, size: 15))
                    .submitLabel(.search)
                    .focused($fieldFocused)
                    .focusedValue(\.isTextInputFocused, fieldFocused ? true : nil)
                    .accessibilityIdentifier("search.inline.query")
                    .onKeyPress(.upArrow) { onMoveSelection(-1) }
                    .onKeyPress(.downArrow) { onMoveSelection(1) }
                    .onSubmit(perform: onSubmit)
                    .onExitCommand(perform: onClose)
                if !query.isEmpty {
                    Button {
                        query = ""
                        fieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
                Button(action: onClose, label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                })
                .buttonStyle(.plain)
                .accessibilityLabel("Close inline search")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.searchAddressBackground, in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 8) {
                scopePicker
                contentSearchToggle
                recentSearchesMenu
                if isSearching { ProgressView().controlSize(.small) }
                Text(statusText)
                    .font(MainFontCatalog.font(faceName: fontFace, size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
