import Foundation

/// Filter types from design part 10. Filters combine with AND.
enum TypeFilter: String, CaseIterable, Codable, Sendable { case documents, images, videos, audio, code, archives }
enum DateFilter: Hashable, Codable, Sendable { case today, yesterday, pastWeek, pastMonth, custom(ClosedRange<Date>) }
enum SizeFilter: Hashable, Codable, Sendable { case small, medium, large, custom(ClosedRange<Int64>) }
enum TagColor: String, CaseIterable, Codable, Sendable { case red, orange, yellow, green, blue, purple, gray }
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
        types.isEmpty && date == nil && size == nil && tags.isEmpty
            && (!FeatureFlags.gitEnabled || git.isEmpty)
            && (!FeatureFlags.commentsEnabled || comments == nil)
    }
}
