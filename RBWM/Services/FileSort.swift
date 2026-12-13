import Foundation

/// Sorting for folder contents (design part 9, brief §8.1). Folders always sort before files.
enum FileSort {

    static func sorted(_ items: [FileItem], by key: SortKey, ascending: Bool, gitStatus: GitStatus? = nil) -> [FileItem] {
        // Resolving each item's path against Git status inside the sort comparator repeats
        // URL normalization and dictionary lookups O(n log n) times. Compute each rank once.
        let gitRanks: [URL: Int]?
        if key == .gitStatus, let gitStatus {
            gitRanks = Dictionary(
                items.map { ($0.url, statusRank($0, in: gitStatus)) },
                uniquingKeysWith: { first, _ in first }
            )
        } else {
            gitRanks = nil
        }

        return items.sorted { firstItem, secondItem in
            if firstItem.isDirectory != secondItem.isDirectory { return firstItem.isDirectory }
            let result = compare(firstItem, secondItem, key, gitStatus: gitStatus, gitRanks: gitRanks)
            if result != .orderedSame {
                return ascending ? result == .orderedAscending : result == .orderedDescending
            }
            return firstItem.name.localizedStandardCompare(secondItem.name) == .orderedAscending
        }
    }

    private static func compare(
        _ firstItem: FileItem,
        _ secondItem: FileItem,
        _ key: SortKey,
        gitStatus: GitStatus?,
        gitRanks: [URL: Int]?
    ) -> ComparisonResult {
        switch key {
        case .name:
            return firstItem.name.localizedStandardCompare(secondItem.name)
        case .dateModified:
            return order(firstItem.modified ?? .distantPast, secondItem.modified ?? .distantPast)
        case .size:
            return order(firstItem.size ?? 0, secondItem.size ?? 0)
        case .kind:
            return firstItem.kind.localizedStandardCompare(secondItem.kind)
        case .tags:
            // Items without tags sort first in ascending order. M9 may refine this.
            return (firstItem.tagNames.first ?? "").localizedStandardCompare(secondItem.tagNames.first ?? "")
        case .gitStatus:
            guard let gitStatus, let gitRanks else {
                return firstItem.name.localizedStandardCompare(secondItem.name)
            }
            return order(gitRanks[firstItem.url] ?? statusRank(firstItem, in: gitStatus),
                         gitRanks[secondItem.url] ?? statusRank(secondItem, in: gitStatus))
        }
    }

    private static func statusRank(_ item: FileItem, in status: GitStatus) -> Int {
        if let entry = status.entry(for: item.url) {
            if entry.isConflicted { return 0 }
            if entry.index == .modified || entry.worktree == .modified || entry.index == .renamed || entry.worktree == .renamed {
                return 1
            }
            if entry.index == .deleted || entry.worktree == .deleted { return 2 }
            if entry.isUntracked || entry.index == .added || entry.worktree == .added { return 3 }
            if entry.index != nil { return 4 }
        }
        if status.isUnpushed(item.url) { return 5 }
        return 6
    }

    private static func order<T: Comparable>(_ firstValue: T, _ secondValue: T) -> ComparisonResult {
        if firstValue < secondValue { return .orderedAscending }
        if firstValue > secondValue { return .orderedDescending }
        return .orderedSame
    }
}
