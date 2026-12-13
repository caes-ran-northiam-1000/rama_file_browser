import Foundation

/// Filter types from design part 10. Filters combine with AND.
enum TypeFilter: String, CaseIterable, Codable, Sendable { case documents, images, videos, audio, code, archives }
enum DateFilter: Hashable, Codable, Sendable { case today, yesterday, pastWeek, pastMonth, custom(ClosedRange<Date>) }
enum SizeFilter: Hashable, Codable, Sendable { case small, medium, large, custom(ClosedRange<Int64>) }
enum TagColor: String, CaseIterable, Codable, Sendable {
    case mercury, venus, earth, mars, jupiter, saturn, uranus, neptune, pluto
}
enum GitFilter: String, CaseIterable, Codable, Sendable {
    case modified, new, deleted, staged, committed

    var displayName: String {
        self == .committed ? "Committed (not pushed)" : rawValue.capitalized
    }
}
enum CommentFilter: String, CaseIterable, Codable, Sendable { case hasComments, noComments }

/// The active filters for a tab. The apply(to:context:) logic lives in
/// FilterSetFiltering (a service-side extension) so this model stays plain data.
struct FilterSet: Hashable, Codable, Sendable {
    var types: Set<TypeFilter> = []
    var date: DateFilter?
    var size: SizeFilter?
    var tags: Set<TagColor> = []
    var git: Set<GitFilter> = []
    var comments: CommentFilter?

    var isEmpty: Bool {
        hasNoActiveFilters(gitEnabled: FeatureFlags.gitEnabled, commentsEnabled: FeatureFlags.commentsEnabled)
    }

    /// Whether any filter would change the listing. Git and comment filters count only while their feature is on.
    /// Taking the flags as parameters lets tests check both states without changing the global flags.
    func hasNoActiveFilters(gitEnabled: Bool, commentsEnabled: Bool) -> Bool {
        types.isEmpty && date == nil && size == nil && tags.isEmpty
            && (!gitEnabled || git.isEmpty)
            && (!commentsEnabled || comments == nil)
    }
}
