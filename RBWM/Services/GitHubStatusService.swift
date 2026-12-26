// swiftlint:disable function_body_length
import Foundation

struct GitHubCheckRun: Decodable, Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let status: String
    let conclusion: String?
    let htmlURL: URL?
    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion
        case htmlURL = "html_url"
    }
}

struct GitHubPullRequestStatus: Decodable, Equatable, Identifiable, Sendable {
    struct Head: Decodable, Equatable, Sendable { let sha: String }
    let number: Int
    let title: String
    let htmlURL: URL
    let state: String
    let draft: Bool
    let head: Head
    var id: Int { number }
    enum CodingKeys: String, CodingKey {
        case number, title, state, draft, head
        case htmlURL = "html_url"
    }
}

struct GitHubRepositoryStatus: Equatable, Sendable {
    let owner: String
    let repository: String
    let branch: String
    let pullRequest: GitHubPullRequestStatus?
    let checks: [GitHubCheckRun]
    var repositorySlug: String { "\(owner)/\(repository)" }
}

enum GitHubStatusError: LocalizedError, Equatable {
    case unsupportedRemote
    case missingCredential
    case accessDenied
    case rateLimited
    case server(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unsupportedRemote: "The active branch does not have a supported github.com remote."
        case .missingCredential: "Connect GitHub in Settings to check pull requests and CI status."
        case .accessDenied: "GitHub denied access. The existing OAuth grant is limited to its current permissions; RBWM will not request broader scopes automatically."
        case .rateLimited: "GitHub's API rate limit has been reached. Try again later."
        case .server(let status): "GitHub returned an unexpected HTTP status (\(status))."
        case .invalidResponse: "GitHub returned an unreadable pull-request or check response."
        }
    }
}

protocol GitHubStatusHTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionGitHubStatusClient: GitHubStatusHTTPClient {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubStatusError.invalidResponse }
        return (data, http)
    }
}

/// Read-only GitHub REST lookups. It uses the existing Keychain token and never mutates remote state.
struct GitHubStatusService: Sendable {
    private let client: any GitHubStatusHTTPClient
    private let credentialToken: @Sendable () throws -> String?

    init(
        client: any GitHubStatusHTTPClient = URLSessionGitHubStatusClient(),
        credentialToken: @escaping @Sendable () throws -> String? = {
            try GitHubCredentialStore.credential()?.token
        }
    ) {
        self.client = client
        self.credentialToken = credentialToken
    }

    func lookup(remoteURL: String, branch: String) async throws -> GitHubRepositoryStatus {
        guard !branch.isEmpty, !branch.contains(where: \.isNewline),
              let repository = Self.parseGitHubRemote(remoteURL) else {
            throw GitHubStatusError.unsupportedRemote
        }
        guard let token = try credentialToken(), !token.isEmpty else {
            throw GitHubStatusError.missingCredential
        }

        let pullURL = try makeURL(
            path: "/repos/\(repository.owner)/\(repository.repository)/pulls",
            query: [
                URLQueryItem(name: "state", value: "open"),
                URLQueryItem(name: "head", value: "\(repository.owner):\(branch)"),
                URLQueryItem(name: "per_page", value: "10")
            ]
        )
        let pullData = try await request(pullURL, token: token)
        let pullRequests: [GitHubPullRequestStatus]
        do {
            pullRequests = try JSONDecoder().decode([GitHubPullRequestStatus].self, from: pullData)
        } catch {
            throw GitHubStatusError.invalidResponse
        }
        guard let pullRequest = pullRequests.first(where: { $0.state == "open" && $0.head.sha.count >= 7 }) else {
            return GitHubRepositoryStatus(
                owner: repository.owner,
                repository: repository.repository,
                branch: branch,
                pullRequest: nil,
                checks: []
            )
        }

        struct Envelope: Decodable {
            let checkRuns: [GitHubCheckRun]
            enum CodingKeys: String, CodingKey { case checkRuns = "check_runs" }
        }
        let checksURL = try makeURL(
            path: "/repos/\(repository.owner)/\(repository.repository)/commits/\(pullRequest.head.sha)/check-runs",
            query: [URLQueryItem(name: "per_page", value: "50")]
        )
        let checkData = try await request(checksURL, token: token)
        let checks: [GitHubCheckRun]
        do {
            checks = try JSONDecoder().decode(Envelope.self, from: checkData).checkRuns
        } catch {
            throw GitHubStatusError.invalidResponse
        }
        return GitHubRepositoryStatus(
            owner: repository.owner,
            repository: repository.repository,
            branch: branch,
            pullRequest: pullRequest,
            checks: checks
        )
    }

    static func parseGitHubRemote(_ value: String) -> (owner: String, repository: String)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let path: String
        if trimmed.hasPrefix("git@github.com:") {
            path = String(trimmed.dropFirst("git@github.com:".count))
        } else if trimmed.hasPrefix("ssh://git@github.com/") {
            path = String(trimmed.dropFirst("ssh://git@github.com/".count))
        } else if let components = URLComponents(string: trimmed),
                  let host = components.host?.lowercased(),
                  host == "github.com",
                  components.scheme == "https" || components.scheme == "http",
                  components.port == nil || components.port == 443 {
            path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            return nil
        }
        let clean = path.hasSuffix(".git") ? String(path.dropLast(4)) : path
        let parts = clean.split(separator: "/")
        guard parts.count == 2,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy {
                  $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
              } }) else {
            return nil
        }
        return (String(parts[0]), String(parts[1]))
    }

    private func makeURL(path: String, query: [URLQueryItem]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = path
        components.queryItems = query
        guard let url = components.url else { throw GitHubStatusError.invalidResponse }
        return url
    }

    private func request(_ url: URL, token: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Rama-File-Browser", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await client.data(for: request)
        switch response.statusCode {
        case 200: return data
        case 401, 403:
            if response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                throw GitHubStatusError.rateLimited
            }
            throw GitHubStatusError.accessDenied
        case 404: throw GitHubStatusError.accessDenied
        default: throw GitHubStatusError.server(response.statusCode)
        }
    }
}
