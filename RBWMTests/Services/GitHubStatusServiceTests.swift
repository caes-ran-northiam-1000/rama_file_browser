import Foundation
import XCTest
@testable import RBWM

private struct StubGitHubStatusClient: GitHubStatusHTTPClient {
    let responses: [String: (Int, Data, [String: String])]
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let (status, data, headers) = responses[url.path],
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            throw GitHubStatusError.invalidResponse
        }
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        return (data, response)
    }
}

final class GitHubStatusServiceTests: XCTestCase {
    func testParsesGitHubHTTPSAndSSHRemotes() {
        XCTAssertEqual(GitHubStatusService.parseGitHubRemote("https://github.com/owner/project.git")?.owner, "owner")
        XCTAssertEqual(GitHubStatusService.parseGitHubRemote("git@github.com:owner/project.git")?.repository, "project")
        XCTAssertEqual(GitHubStatusService.parseGitHubRemote("ssh://git@github.com/owner/project")?.owner, "owner")
        XCTAssertNil(GitHubStatusService.parseGitHubRemote("git@gitlab.com:owner/project.git"))
        XCTAssertNil(GitHubStatusService.parseGitHubRemote("https://github.com/owner"))
    }

    func testLoadsPullRequestAndChecksWithGETOnly() async throws {
        let sha = String(repeating: "a", count: 40)
        let pulls = Data("""
        [{"number":12,"title":"Improve browser","html_url":"https://github.com/owner/repo/pull/12","state":"open","draft":false,"head":{"sha":"\(sha)"}}]
        """.utf8)
        let checks = Data("""
        {"check_runs":[{"id":91,"name":"macOS CI","status":"completed","conclusion":"success","html_url":"https://github.com/owner/repo/actions/runs/91"}]}
        """.utf8)
        let client = StubGitHubStatusClient(responses: [
            "/repos/owner/repo/pulls": (200, pulls, [:]),
            "/repos/owner/repo/commits/\(sha)/check-runs": (200, checks, [:])
        ])
        let result = try await GitHubStatusService(client: client, credentialToken: { "token" })
            .lookup(remoteURL: "git@github.com:owner/repo.git", branch: "feature/work")
        XCTAssertEqual(result.pullRequest?.number, 12)
        XCTAssertEqual(result.checks.first?.name, "macOS CI")
        XCTAssertEqual(result.checks.first?.conclusion, "success")
    }

    func testNoMatchingPullRequestReturnsEmptyStatus() async throws {
        let client = StubGitHubStatusClient(responses: ["/repos/owner/repo/pulls": (200, Data("[]".utf8), [:])])
        let result = try await GitHubStatusService(client: client, credentialToken: { "token" })
            .lookup(remoteURL: "https://github.com/owner/repo", branch: "none")
        XCTAssertNil(result.pullRequest)
        XCTAssertTrue(result.checks.isEmpty)
    }

    func testRateLimitAndAccessDeniedAreDistinct() async throws {
        let rate = StubGitHubStatusClient(responses: ["/repos/owner/repo/pulls": (403, Data(), ["X-RateLimit-Remaining": "0"])])
        do {
            _ = try await GitHubStatusService(client: rate, credentialToken: { "token" })
                .lookup(remoteURL: "https://github.com/owner/repo", branch: "main")
            XCTFail("Expected rate limit.")
        } catch let error as GitHubStatusError {
            XCTAssertEqual(error, .rateLimited)
        }
        let denied = StubGitHubStatusClient(responses: ["/repos/owner/repo/pulls": (403, Data(), ["X-RateLimit-Remaining": "1"])])
        do {
            _ = try await GitHubStatusService(client: denied, credentialToken: { "token" })
                .lookup(remoteURL: "https://github.com/owner/repo", branch: "main")
            XCTFail("Expected authorization denial.")
        } catch let error as GitHubStatusError {
            XCTAssertEqual(error, .accessDenied)
        }
    }

    func testMissingCredentialDoesNotMakeNetworkRequest() async throws {
        let service = GitHubStatusService(client: StubGitHubStatusClient(responses: [:]), credentialToken: { nil })
        do {
            _ = try await service.lookup(remoteURL: "https://github.com/owner/repo", branch: "main")
            XCTFail("Expected missing credential.")
        } catch let error as GitHubStatusError {
            XCTAssertEqual(error, .missingCredential)
        }
    }
}
