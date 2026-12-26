import Foundation

/// Sorting for folder contents (design part 9, brief §8.1). Folders always sort before files.
enum FileSort {

    static func sorted(
        _ items: [FileItem],
        by key: SortKey,
        ascending: Bool,
        gitStatus: GitStatus? = nil
    ) -> [FileItem] {
        let ranks = rankLookup(for: items, and: [], by: key, gitStatus: gitStatus)
        return items.sorted {
            isOrderedBefore(
                $0, $1, by: key, ascending: ascending, gitStatus: gitStatus, gitRanks: ranks
            )
        }
    }

    /// Merges a new, sorted batch into an existing presentation without sorting old entries again.
    static func merging(
        _ existingSorted: [FileItem],
        with additions: [FileItem],
        by key: SortKey,
        ascending: Bool,
        gitStatus: GitStatus? = nil
    ) -> [FileItem] {
        guard !additions.isEmpty else { return existingSorted }
        let sortedAdditions = sorted(additions, by: key, ascending: ascending, gitStatus: gitStatus)
        guard !existingSorted.isEmpty else { return sortedAdditions }

        let ranks = rankLookup(
            for: existingSorted, and: sortedAdditions, by: key, gitStatus: gitStatus
        )
        var merged: [FileItem] = []
        merged.reserveCapacity(existingSorted.count + sortedAdditions.count)
        var existingIndex = 0
        var additionIndex = 0

        while existingIndex < existingSorted.count, additionIndex < sortedAdditions.count {
            let existing = existingSorted[existingIndex]
            let addition = sortedAdditions[additionIndex]
            // Prefer existing entries on comparator ties to preserve the stable order of the full listing.
            if isOrderedBefore(
                addition, existing, by: key, ascending: ascending, gitStatus: gitStatus, gitRanks: ranks
            ) {
                merged.append(addition)
                additionIndex += 1
            } else {
                merged.append(existing)
                existingIndex += 1
            }
        }
        if existingIndex < existingSorted.count {
            merged.append(contentsOf: existingSorted[existingIndex...])
        }
        if additionIndex < sortedAdditions.count {
            merged.append(contentsOf: sortedAdditions[additionIndex...])
        }
        return merged
    }

    private static func rankLookup(
        for first: [FileItem],
        and second: [FileItem],
        by key: SortKey,
        gitStatus: GitStatus?
    ) -> [URL: Int]? {
        guard key == .gitStatus, let gitStatus else { return nil }
        var ranks: [URL: Int] = [:]
        ranks.reserveCapacity(first.count + second.count)
        for item in first {
            ranks[item.url] = statusRank(item, in: gitStatus)
        }
        for item in second {
            ranks[item.url] = statusRank(item, in: gitStatus)
        }
        return ranks
    }

    private static func isOrderedBefore(
        _ firstItem: FileItem,
        _ secondItem: FileItem,
        by key: SortKey,
        ascending: Bool,
        gitStatus: GitStatus?,
        gitRanks: [URL: Int]?
    ) -> Bool {
        if firstItem.isDirectory != secondItem.isDirectory { return firstItem.isDirectory }
        let result = compare(firstItem, secondItem, key, gitStatus: gitStatus, gitRanks: gitRanks)
        if result != .orderedSame {
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
        return firstItem.name.localizedStandardCompare(secondItem.name) == .orderedAscending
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
        case .gitStatus:
            guard let gitStatus, let gitRanks else {
                return firstItem.name.localizedStandardCompare(secondItem.name)
            }
            return order(
                gitRanks[firstItem.url] ?? statusRank(firstItem, in: gitStatus),
                gitRanks[secondItem.url] ?? statusRank(secondItem, in: gitStatus)
            )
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
