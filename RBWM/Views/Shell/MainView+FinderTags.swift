import AppKit
import SwiftUI

/// Finder tag actions operate on the current multi-selection when the context-menu target
/// belongs to it, and use the same per-window operation queue and refresh pipeline as moves.
@MainActor
extension MainView {
    func toggleFinderTag(_ tagName: String, for item: FileItem, in tab: TabModel) {
        let targets = finderTagTargets(for: item, in: tab)
        let tagsByItem = targets.map { FinderTagService.currentTags(on: $0.url) }
        let shouldAdd = FinderTagService.shouldAdd(tagName, currentTags: tagsByItem)
        updateFinderTags(targets, tagName: tagName, present: shouldAdd, in: tab)
    }

    func clearFinderTags(for item: FileItem, in tab: TabModel) {
        updateFinderTags(
            finderTagTargets(for: item, in: tab),
            tagName: nil,
            present: nil,
            in: tab
        )
    }

    private func finderTagTargets(for item: FileItem, in tab: TabModel) -> [FileItem] {
        guard tab.selection.contains(item.id) else { return [item] }
        let selection = selectedItems(in: tab)
        return selection.isEmpty ? [item] : selection
    }

    private func updateFinderTags(
        _ items: [FileItem],
        tagName: String?,
        present: Bool?,
        in tab: TabModel
    ) {
        guard !items.isEmpty else { return }
        let title: String
        let activityText: String
        if let tagName, let present {
            title = present ? "Adding Finder tag" : "Removing Finder tag"
            activityText = "\(present ? "Added" : "Removed") Finder tag: \(tagName)"
        } else {
            title = "Clearing Finder tags"
            activityText = "Cleared Finder tags"
        }

        Task {
            var changedURLs: [URL] = []
            let didStart = await fileOperationCenter.runBatch(title: title, items: items.map(\.url)) { url in
                let didChange: Bool
                if let tagName, let present {
                    didChange = try FinderTagService.set(tagName, present: present, on: url)
                } else {
                    didChange = try FinderTagService.clear(on: url)
                }
                if didChange { changedURLs.append(url) }
            }
            guard didStart else {
                showErrorMessage(String(localized: "Another file operation is already running in this window."))
                return
            }
            if !changedURLs.isEmpty {
                let parentFolders = Set(changedURLs.map { $0.deletingLastPathComponent().standardizedFileURL })
                parentFolders.forEach(postFolderContentsChanged)
                recordActivity(
                    .finderTag,
                    activityText,
                    at: folderURL(of: tab),
                    details: "\(changedURLs.count) item(s)"
                )
                await refreshTab(id: tab.id)
            }
            if case .completedWithErrors(let message) = fileOperationCenter.progress?.state {
                showErrorMessage(message)
            }
        }
    }
}
