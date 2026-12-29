import Foundation

struct GitCommitDiffWindow: Codable, Hashable, Identifiable {
    let id: UUID
    let commit: GitCommit
    let root: URL
    let gitOverridePath: String?

    init(
        id: UUID = UUID(),
        commit: GitCommit,
        root: URL,
        gitOverridePath: String?
    ) {
        self.id = id
        self.commit = commit
        self.root = root
        self.gitOverridePath = gitOverridePath
    }
}
