/// Sort keys (design part 9). Folders always sort before files.
enum SortKey: String, CaseIterable, Codable, Sendable {
    case name, dateModified, size, kind, gitStatus

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if value == "tags" {
            self = .name
        } else if let sortKey = Self(rawValue: value) {
            self = sortKey
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown sort key: \(value)"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
