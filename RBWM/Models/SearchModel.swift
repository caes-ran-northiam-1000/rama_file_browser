import Foundation
import Observation

/// State and search lifecycle for one search window.
///
/// The window drives it with `.task(id:)`, so a new query, a toggle change or closing the window
/// cancels the running search automatically. Results are streamed in; the previous results stay on
/// screen until the first batch of the new search arrives, so typing does not flicker.
@MainActor @Observable
final class SearchModel {
    enum Phase: Equatable {
        case idle
        case searching
        case finished
        case failed(String)
    }

    /// The folder that opened this window. Non-global searches stay inside it (and its subfolders).
    let root: URL
    var query: String
    var isGlobal = false

    private(set) var results: [FileItem] = []
    private(set) var phase: Phase = .idle
    private(set) var isTruncated = false
    /// Bumped when the user presses Return so the search re-runs immediately.
    private(set) var submitCount = 0

    @ObservationIgnored private let service = SearchService()
    @ObservationIgnored private var seen = Set<URL>()
    @ObservationIgnored private(set) var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\FileItem.name)]
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var forceImmediate = false

    init(root: URL, query: String = "") {
        self.root = root
        self.query = query
    }

    func submit() {
        forceImmediate = true
        submitCount += 1
    }

    func resort(_ order: [KeyPathComparator<FileItem>]) {
        sortOrder = order
        results.sort(using: order)
    }

    /// Runs one search to completion. Cancelling the calling task abandons it without touching state.
    func run(text: String, global: Bool, showHidden: Bool) async {
        let immediate = forceImmediate || lastText == nil
        forceImmediate = false
        let textChanged = text != lastText
        lastText = text

        guard !text.isEmpty else {
            reset()
            return
        }

        guard await shouldDebounce(textChanged: textChanged, immediate: immediate) else { return }

        phase = .searching
        isTruncated = false
        var replacePrevious = true

        let searchQuery = SearchQuery(
            text: text,
            scope: global ? .global : .recursive,
            root: root,
            naturalLanguage: false
        )

        await processSearch(
            searchQuery: searchQuery,
            showHidden: showHidden,
            replacePrevious: &replacePrevious
        )
    }

    // MARK: - Private helpers

    private func shouldDebounce(textChanged: Bool, immediate: Bool) async -> Bool {
        // Debounce typing; toggles and Return start right away.
        if textChanged && !immediate {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return false }
        }
        return true
    }

    private func processSearch(
        searchQuery: SearchQuery,
        showHidden: Bool,
        replacePrevious: inout Bool
    ) async {
        do {
            for try await event in service.stream(
                searchQuery, showHidden: showHidden, limit: SearchService.panelLimit
            ) {
                try Task.checkCancellation()
                switch event {
                case .items(let batch):
                    if replacePrevious {
                        clearResults()
                        replacePrevious = false
                    }
                    let fresh = batch.filter { seen.insert($0.id).inserted }
                    results.append(contentsOf: fresh)
                    results.sort(using: sortOrder)
                case .truncated:
                    isTruncated = true
                }
            }
            // A cancelled stream simply ends, so check again before reporting completion.
            if Task.isCancelled { return }
            if replacePrevious { clearResults() }
            phase = .finished
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            if replacePrevious { clearResults() }
            phase = .failed(error.localizedDescription)
        }
    }

    private func reset() {
        clearResults()
        isTruncated = false
        phase = .idle
    }

    private func clearResults() {
        results = []
        seen = []
    }
}

/// Sort keys for columns whose underlying values are optional.
extension FileItem {
    var searchSortSize: Int64 { size ?? -1 }
    var searchSortModified: Date { modified ?? .distantPast }
    var searchSortLocation: String { url.deletingLastPathComponent().path }
}
