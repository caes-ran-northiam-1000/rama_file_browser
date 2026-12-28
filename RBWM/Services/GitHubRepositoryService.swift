import Foundation

struct GitHubRepositoryOwner: Decodable, Equatable, Sendable {
    let login: String
    let avatarURL: URL?
    let htmlURL: URL?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarURL = "avatar_url"
        case htmlURL = "html_url"
    }
}

struct GitHubAccountRepository: Decodable, Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let fullName: String
    let owner: GitHubRepositoryOwner
    let description: String?
    let htmlURL: URL
    let cloneURL: URL
    let sshURL: String?
    let homepage: String?
    let language: String?
    let isPrivate: Bool
    let isFork: Bool
    let isArchived: Bool
    let isDisabled: Bool
    let hasIssues: Bool
    let hasWiki: Bool
    let defaultBranch: String
    let stargazersCount: Int
    let watchersCount: Int
    let forksCount: Int
    let openIssuesCount: Int
    let size: Int
    let topics: [String]?
    let createdAt: Date?
    let updatedAt: Date?
    let pushedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, owner, description, homepage, language, topics, size
        case fullName = "full_name"
        case htmlURL = "html_url"
        case cloneURL = "clone_url"
        case sshURL = "ssh_url"
        case isPrivate = "private"
        case isFork = "fork"
        case isArchived = "archived"
        case isDisabled = "disabled"
        case hasIssues = "has_issues"
        case hasWiki = "has_wiki"
        case defaultBranch = "default_branch"
        case stargazersCount = "stargazers_count"
        case watchersCount = "watchers_count"
        case forksCount = "forks_count"
        case openIssuesCount = "open_issues_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case pushedAt = "pushed_at"
    }
}

struct GitHubAccountProfile: Decodable, Equatable, Sendable {
    let login: String
    let name: String?
    let avatarURL: URL?
    let htmlURL: URL?
    let publicRepos: Int
    let followers: Int
    let following: Int
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case login, name, followers, following
        case avatarURL = "avatar_url"
        case htmlURL = "html_url"
        case publicRepos = "public_repos"
        case createdAt = "created_at"
    }
}

struct GitHubRepositoryDraft: Equatable, Sendable {
    var name: String
    var summary: String
    var homepage: String
    var hasIssues: Bool
    var hasWiki: Bool
    var initializeWithReadme: Bool

    var normalizedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var validationMessage: String? {
        let value = normalizedName
        guard !value.isEmpty else { return "Enter a repository name." }
        guard value.count <= 100 else { return "Repository names must be 100 characters or fewer." }
        guard value.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            return "Use letters, numbers, periods, hyphens or underscores in the repository name."
        }
        guard value != "." && value != ".." else { return "Choose a different repository name." }
        return nil
    }
}

enum GitHubRepositoryAPIError: LocalizedError, Equatable {
    case missingCredential
    case rateLimited
    case accessDenied
    case notFound
    case validation(String)
    case server(Int, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingCredential:
            "Connect your GitHub account in Settings before using My Repo."
        case .rateLimited:
            "GitHub's API rate limit has been reached. Try again after the limit resets."
        case .accessDenied:
            "GitHub denied this operation. The current connection is limited to public repositories."
        case .notFound:
            "GitHub could not find that repository or account."
        case .validation(let message):
            message
        case .server(let status, let message):
            "GitHub returned an error (\(status)): \(message)"
        case .invalidResponse:
            "GitHub returned a response that Rama could not understand."
        }
    }
}

private struct GitHubAuthenticatedUserPayload: Decodable {
    let login: String
    let name: String?
    let avatarURL: URL?
    let htmlURL: URL?
    let publicRepos: Int
    let followers: Int
    let following: Int
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case login, name, followers, following
        case avatarURL = "avatar_url"
        case htmlURL = "html_url"
        case publicRepos = "public_repos"
        case createdAt = "created_at"
    }

    var profile: GitHubAccountProfile {
        GitHubAccountProfile(
            login: login,
            name: name,
            avatarURL: avatarURL,
            htmlURL: htmlURL,
            publicRepos: publicRepos,
            followers: followers,
            following: following,
            createdAt: createdAt
        )
    }
}

private struct GitHubCreateRepositoryPayload: Encodable {
    let name: String
    let description: String?
    let homepage: String?
    let isPrivate: Bool
    let hasIssues: Bool
    let hasWiki: Bool
    let autoInit: Bool

    enum CodingKeys: String, CodingKey {
        case name, description, homepage
        case isPrivate = "private"
        case hasIssues = "has_issues"
        case hasWiki = "has_wiki"
        case autoInit = "auto_init"
    }
}

private struct GitHubUpdateRepositoryPayload: Encodable {
    let description: String?
    let homepage: String?
    let hasIssues: Bool
    let hasWiki: Bool

    enum CodingKeys: String, CodingKey {
        case description, homepage
        case hasIssues = "has_issues"
        case hasWiki = "has_wiki"
    }
}

/// Authenticated access limited to the permissions granted by the existing Device Flow token.
/// This service deliberately supports public repositories only; it never requests broader scopes.
actor GitHubRepositoryService {
    private let session: URLSession
    private let credentialToken: @Sendable () throws -> String?

    init(
        session: URLSession = .shared,
        credentialToken: @escaping @Sendable () throws -> String? = {
            try GitHubCredentialStore.credential()?.token
        }
    ) {
        self.session = session
        self.credentialToken = credentialToken
    }

    func accountProfile() async throws -> GitHubAccountProfile {
        let data = try await request(method: "GET", path: "/user")
        do {
            return try makeDecoder().decode(GitHubAuthenticatedUserPayload.self, from: data).profile
        } catch {
            throw GitHubRepositoryAPIError.invalidResponse
        }
    }

    func listOwnedPublicRepositories() async throws -> [GitHubAccountRepository] {
        var repositories: [GitHubAccountRepository] = []
        var page = 1
        while page <= 1_000 {
            var components = URLComponents(string: "https://api.github.com/user/repos")
            components?.queryItems = [
                URLQueryItem(name: "visibility", value: "public"),
                URLQueryItem(name: "affiliation", value: "owner"),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "direction", value: "desc"),
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "page", value: String(page))
            ]
            guard let path = components?.url?.pathAndQuery else {
                throw GitHubRepositoryAPIError.invalidResponse
            }
            let data = try await request(method: "GET", path: path)
            let batch: [GitHubAccountRepository]
            do {
                batch = try makeDecoder().decode([GitHubAccountRepository].self, from: data)
            } catch {
                throw GitHubRepositoryAPIError.invalidResponse
            }
            repositories.append(contentsOf: batch)
            if batch.count < 100 { break }
            page += 1
        }
        return repositories
    }

    func createPublicRepository(_ draft: GitHubRepositoryDraft) async throws -> GitHubAccountRepository {
        guard draft.validationMessage == nil else {
            throw GitHubRepositoryAPIError.validation(draft.validationMessage ?? "Invalid repository name.")
        }
        let payload = GitHubCreateRepositoryPayload(
            name: draft.normalizedName,
            description: cleaned(draft.summary),
            homepage: cleaned(draft.homepage),
            isPrivate: false,
            hasIssues: draft.hasIssues,
            hasWiki: draft.hasWiki,
            autoInit: draft.initializeWithReadme
        )
        let data = try await request(method: "POST", path: "/user/repos", body: try JSONEncoder().encode(payload))
        do {
            return try makeDecoder().decode(GitHubAccountRepository.self, from: data)
        } catch {
            throw GitHubRepositoryAPIError.invalidResponse
        }
    }

    func updatePublicRepository(
        owner: String,
        repository: String,
        draft: GitHubRepositoryDraft
    ) async throws -> GitHubAccountRepository {
        let payload = GitHubUpdateRepositoryPayload(
            description: cleaned(draft.summary),
            homepage: cleaned(draft.homepage),
            hasIssues: draft.hasIssues,
            hasWiki: draft.hasWiki
        )
        let path = "/repos/\(owner)/\(repository)"
        let data = try await request(method: "PATCH", path: path, body: try JSONEncoder().encode(payload))
        do {
            return try makeDecoder().decode(GitHubAccountRepository.self, from: data)
        } catch {
            throw GitHubRepositoryAPIError.invalidResponse
        }
    }

    private func cleaned(_ value: String) -> String? {
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) { return date }
            let standard = ISO8601DateFormatter()
            guard let date = standard.date(from: value) else {
                throw DecodingError.dataCorruptedError(
                    in: try decoder.singleValueContainer(),
                    debugDescription: "Invalid GitHub timestamp."
                )
            }
            return date
        }
        return decoder
    }

    private func request(method: String, path: String, body: Data? = nil) async throws -> Data {
        guard let token = try credentialToken(), !token.isEmpty else {
            throw GitHubRepositoryAPIError.missingCredential
        }
        let urlString = path.hasPrefix("https://")
            ? path
            : "https://api.github.com\(path)"
        guard let url = URL(string: urlString) else {
            throw GitHubRepositoryAPIError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Rama-File-Browser", forHTTPHeaderField: "User-Agent")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubRepositoryAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 403,
               http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                throw GitHubRepositoryAPIError.rateLimited
            }
            let message = (try? JSONDecoder().decode(GitHubAPIErrorPayload.self, from: data).message)
                ?? "The request could not be completed."
            switch http.statusCode {
            case 401: throw GitHubRepositoryAPIError.missingCredential
            case 403: throw GitHubRepositoryAPIError.accessDenied
            case 404: throw GitHubRepositoryAPIError.notFound
            case 422: throw GitHubRepositoryAPIError.validation(message)
            default: throw GitHubRepositoryAPIError.server(http.statusCode, message)
            }
        }
        return data
    }
}

private struct GitHubAPIErrorPayload: Decodable {
    let message: String
}

private extension URL {
    var pathAndQuery: String {
        (URLComponents(url: self, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? path)
            + (URLComponents(url: self, resolvingAgainstBaseURL: false)?.percentEncodedQuery.map { "?\($0)" } ?? "")
    }
}
