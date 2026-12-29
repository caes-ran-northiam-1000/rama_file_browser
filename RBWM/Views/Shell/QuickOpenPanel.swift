import SwiftUI

struct QuickOpenPanel: View {
    let startingFolderURL: URL
    let onOpen: (URL, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isQueryFocused: Bool
    @State private var query = ""
    @State private var index: QuickOpenIndex?
    @State private var results: [QuickOpenEntry] = []
    @State private var selectedIndex = 0
    @State private var isLoading = true
    @State private var errorMessage: String?
    private let service = QuickOpenService()

    private var matchingTaskID: String {
        "\(query)|\(index?.root.path ?? "")|\(index?.entries.count ?? 0)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.textSecondary)
                TextField("Search project files", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isQueryFocused)
                    .focusedValue(\.isTextInputFocused, isQueryFocused ? true : nil)
                    .accessibilityIdentifier("quickOpen.query")
                    .onKeyPress(.downArrow) {
                        moveSelection(by: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        moveSelection(by: -1)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        openSelected()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        dismiss()
                        return .handled
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear quick open search")
                }
            }
            .padding(14)

            Divider()

            Group {
                if isLoading {
                    ProgressView("Indexing Git files…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                } else if let errorMessage {
                    ContentUnavailableView(
                        "Project files unavailable",
                        systemImage: "folder.badge.questionmark",
                        description: Text(errorMessage)
                    )
                    .transition(.opacity)
                } else if results.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty ? "No project files" : "No matching files",
                        systemImage: "doc.magnifyingglass",
                        description: Text(
                            query.isEmpty
                                ? "This folder is not inside a Git repository."
                                : "Try a shorter query or a different path segment."
                        )
                    )
                    .transition(.opacity)
                } else {
                    resultList
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rbwmAnimate("\(isLoading)|\(errorMessage ?? "")|\(results.count)", using: RBWMMotion.content)

            Divider()
            HStack {
                Text(index?.root.path ?? startingFolderURL.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                Text("↑↓ Navigate   ↩ Open   Esc Close")
                    .foregroundStyle(Color.textSecondary)
            }
            .rbwmFont(size: 11)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 620, height: 480)
        .task(id: startingFolderURL.standardizedFileURL.path) {
            await loadIndex()
        }
        .task(id: matchingTaskID) {
            await updateMatches()
        }
        .onChange(of: isLoading) { _, loading in
            if !loading { isQueryFocused = true }
        }
    }

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { row, entry in
                        Button {
                            selectedIndex = row
                            open(entry)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.isDirectory ? "folder" : "doc.text")
                                    .foregroundStyle(entry.isDirectory ? Color.themeAccent : Color.textSecondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(URL(fileURLWithPath: entry.path).lastPathComponent)
                                        .rbwmFont(size: 14, weight: .medium)
                                        .lineLimit(1)
                                    Text(entry.path)
                                        .rbwmFont(size: 11)
                                        .foregroundStyle(Color.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                row == selectedIndex ? Color.themeAccent.opacity(0.16) : .clear,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .contentShape(Rectangle())
                                .rbwmAnimate(row == selectedIndex, using: RBWMMotion.selection)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("quickOpen.result.\(row)")
                        .accessibilityLabel("\(entry.path) \(entry.isDirectory ? "folder" : "file")")
                        .id(row)
                    }
                }
                .padding(8)
            }
            .onChange(of: selectedIndex) { _, row in
                if results.indices.contains(row) {
                    proxy.scrollTo(row, anchor: .center)
                }
            }
        }
    }

    private func loadIndex() async {
        isLoading = true
        errorMessage = nil
        index = nil
        results = []
        do {
            index = try await service.index(startingAt: startingFolderURL)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func updateMatches() async {
        guard let index else { return }
        do {
            try await Task.sleep(for: .milliseconds(50))
            let entries = index.entries
            let queryText = query
            let matches = try await Task.detached(priority: .userInitiated) {
                try QuickOpenMatcher.rank(entries, query: queryText)
            }.value
            guard !Task.isCancelled else { return }
            results = matches
            selectedIndex = 0
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func moveSelection(by delta: Int) {
        guard !results.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + results.count) % results.count
    }

    private func openSelected() {
        guard results.indices.contains(selectedIndex) else { return }
        open(results[selectedIndex])
        dismiss()
    }

    private func open(_ entry: QuickOpenEntry) {
        guard let root = index?.root else { return }
        onOpen(
            root.appendingPathComponent(entry.path, isDirectory: entry.isDirectory),
            entry.isDirectory
        )
    }
}
