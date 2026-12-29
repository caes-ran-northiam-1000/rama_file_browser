import Foundation

struct RemoteProviderCapabilities: OptionSet, Codable, Sendable {
    let rawValue: Int

    static let browse = RemoteProviderCapabilities(rawValue: 1 << 0)
    static let inspectMetadata = RemoteProviderCapabilities(rawValue: 1 << 1)
    static let download = RemoteProviderCapabilities(rawValue: 1 << 2)
    static let upload = RemoteProviderCapabilities(rawValue: 1 << 3)
    static let rename = RemoteProviderCapabilities(rawValue: 1 << 4)
    static let delete = RemoteProviderCapabilities(rawValue: 1 << 5)

    init(rawValue: Int) { self.rawValue = rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        rawValue = try container.decode(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Capability defaults are intentionally conservative. A provider must explicitly opt in to
/// mutation or transfer support before shared remote UI is allowed to expose those commands.
extension RemoteStorageProvider {
    var capabilities: RemoteProviderCapabilities {
        [.browse, .inspectMetadata]
    }

    var supportsMutations: Bool {
        capabilities.contains([.upload, .rename, .delete])
    }
}
