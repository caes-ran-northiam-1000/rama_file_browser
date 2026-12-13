/// Sort keys (design part 9). Folders always sort before files.
enum SortKey: String, CaseIterable, Codable, Sendable {
    case name, dateModified, size, kind, tags, gitStatus
}
