import Foundation
import UniformTypeIdentifiers

/// Applies the filters supported by the current item metadata. Filters combine with AND.
enum FilterSetFiltering {
    static func apply(
        _ items: [FileItem],
        filters: FilterSet,
        now: Date = Date(),
        gitStatus: GitStatus? = nil,
        commentedNames: Set<String> = [],
        gitEnabled: Bool = FeatureFlags.gitEnabled,
        commentsEnabled: Bool = FeatureFlags.commentsEnabled
    ) -> [FileItem] {
        guard !filters.hasNoActiveFilters(gitEnabled: gitEnabled, commentsEnabled: commentsEnabled) else { return items }

        // Resolve values that are constant for the whole listing once, not once per row.
        let dateContext = DateFilterContext(now: now)
        let tagSearchTerms = filters.tags.map(TagService.finderName(for:))

        return items.filter { item in
            if !filters.types.isEmpty && !filters.types.contains(where: { matchesType(item, filter: $0) }) {
                return false
            }
            if let dateFilter = filters.date,
               !dateContext.matches(item.modified, filter: dateFilter) { return false }
            if let sizeFilter = filters.size, !matchesSize(item, filter: sizeFilter) { return false }
            if !tagSearchTerms.isEmpty && !item.tagNames.contains(where: { tagName in
                tagSearchTerms.contains { tagName.localizedCaseInsensitiveContains($0) }
            }) { return false }
            if gitEnabled, !filters.git.isEmpty,
               !matchesGit(item, filters: filters.git, status: gitStatus) { return false }
            if commentsEnabled, let commentFilter = filters.comments {
                let hasComment = commentedNames.contains(item.name)
                if commentFilter == .hasComments && !hasComment { return false }
                if commentFilter == .noComments && hasComment { return false }
            }
            return true
        }
    }

    private static func matchesType(_ item: FileItem, filter: TypeFilter) -> Bool {
        guard !item.isDirectory, let type = item.contentType else { return false }
        switch filter {
        case .documents:
            return type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .rtf)
        case .images:
            return type.conforms(to: .image)
        case .videos:
            return type.conforms(to: .movie) || type.conforms(to: .video)
        case .audio:
            return type.conforms(to: .audio)
        case .code:
            return type.conforms(to: .sourceCode) || type.conforms(to: .script)
        case .archives:
            return type.conforms(to: .archive)
        }
    }

    private struct DateFilterContext {
        let now: Date
        let calendar: Calendar
        let yesterday: Date?
        let pastWeek: Date
        let pastMonth: Date

        init(now: Date) {
            let calendar = Calendar.current
            self.now = now
            self.calendar = calendar
            yesterday = calendar.date(byAdding: .day, value: -1, to: now)
            pastWeek = calendar.date(byAdding: .day, value: -7, to: now) ?? .distantPast
            pastMonth = calendar.date(byAdding: .month, value: -1, to: now) ?? .distantPast
        }

        func matches(_ modified: Date?, filter: DateFilter) -> Bool {
            guard let modified else { return false }
            switch filter {
            case .today:
                return calendar.isDate(modified, inSameDayAs: now)
            case .yesterday:
                guard let yesterday else { return false }
                return calendar.isDate(modified, inSameDayAs: yesterday)
            case .pastWeek:
                return modified >= pastWeek
            case .pastMonth:
                return modified >= pastMonth
            case .custom(let range):
                return range.contains(modified)
            }
        }
    }

    private static func matchesSize(_ item: FileItem, filter: SizeFilter) -> Bool {
        guard let size = item.size else { return false }
        switch filter {
        case .small: return size < 1_000_000
        case .medium: return (1_000_000..<100_000_000).contains(size)
        case .large: return size >= 100_000_000
        case .custom(let range): return range.contains(size)
        }
    }

    private static func matchesGit(_ item: FileItem, filters: Set<GitFilter>, status: GitStatus?) -> Bool {
        guard let status else { return false }
        // The committed filter means a file in a local commit that is not on its upstream.
        // Such paths are clean in the working tree and therefore absent from porcelain status.
        let isUnpushed = status.isUnpushed(item.url)
        guard let entry = status.entry(for: item.url) else { return filters.contains(.committed) && isUnpushed }
        let isModified = entry.index == .modified || entry.worktree == .modified || entry.index == .renamed || entry.worktree == .renamed
        let isNew = entry.isUntracked || entry.index == .added || entry.worktree == .added
        let isDeleted = entry.index == .deleted || entry.worktree == .deleted
        let isStaged = entry.index != nil
        return (filters.contains(.modified) && isModified)
            || (filters.contains(.new) && isNew)
            || (filters.contains(.deleted) && isDeleted)
            || (filters.contains(.staged) && isStaged)
            || (filters.contains(.committed) && isUnpushed)
    }
}
