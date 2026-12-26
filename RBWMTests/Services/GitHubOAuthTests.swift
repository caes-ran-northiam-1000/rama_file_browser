import Foundation
import XCTest
@testable import RBWM

final class GitHubOAuthTests: XCTestCase {
    func testDeviceFlowRequestsRequiredScopesAndSavesAccountLogin() async throws {
        let responses = [
            "/login/device/code": [
                (200, Data(#"{"device_code":"device-test","user_code":"ABCD-EFGH","verification_uri":"https://github.com/login/device","expires_in":60,"interval":1}"#.utf8))
            ],
            "/login/oauth/access_token": [
                (200, Data(#"{"access_token":"test-token","scope":"public_repo read:user","token_type":"bearer"}"#.utf8))
            ],
            "/user": [
                (200, Data(#"{"login":"octocat"}"#.utf8))
            ]
        ]
        GitHubMockURLProtocol.reset(responses)
        defer { GitHubMockURLProtocol.reset([:]) }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubMockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let service = GitHubOAuthService(session: session) { credential in
            XCTAssertEqual(credential.login, "x-access-token")
            XCTAssertEqual(credential.token, "test-token")
            XCTAssertEqual(credential.accountLogin, "octocat")
        }

        let authorization = try await service.requestDeviceAuthorization()
        XCTAssertEqual(authorization.userCode, "ABCD-EFGH")
        XCTAssertEqual(authorization.verificationURL.absoluteString, "https://github.com/login/device")
        let connection = try await service.authorize(authorization)
        XCTAssertEqual(connection.accountLogin, "octocat")

        let requests = GitHubMockURLProtocol.requests()
        let bodies = GitHubMockURLProtocol.requestBodies()
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(
            formFields(from: bodies[0]),
            ["client_id": GitHubOAuthService.clientID, "scope": "public_repo read:user"]
        )
        XCTAssertEqual(
            formFields(from: bodies[1]),
            [
                "client_id": GitHubOAuthService.clientID,
                "device_code": "device-test",
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
            ]
        )
        XCTAssertEqual(requests[2].httpMethod, "GET")
        XCTAssertEqual(requests[2].url?.path, "/user")
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "User-Agent"), "Rama-File-Browser")
    }

    func testExistingCredentialWithoutAccountLoginDecodes() throws {
        let data = Data(#"{"login":"x-access-token","token":"old-token"}"#.utf8)

        let credential = try JSONDecoder().decode(GitHubCredential.self, from: data)

        XCTAssertEqual(credential.login, "x-access-token")
        XCTAssertEqual(credential.token, "old-token")
        XCTAssertNil(credential.accountLogin)
    }

    private func formFields(from body: Data?) -> [String: String] {
        guard let body,
              let encoded = String(data: body, encoding: .utf8),
              let components = URLComponents(string: "https://github.com/?\(encoded)") else {
            return [:]
        }
        return Dictionary(
            components.queryItems?.compactMap { item in item.value.map { (item.name, $0) } } ?? [],
            uniquingKeysWith: { _, latest in latest }
        )
    }
}

// URLProtocol's override hooks must remain class methods.
// swiftlint:disable static_over_final_class
private final class GitHubMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let store = GitHubMockResponseStore()

    static func reset(_ responses: [String: [(Int, Data)]]) {
        store.reset(responses)
    }

    static func requests() -> [URLRequest] {
        store.requests()
    }

    static func requestBodies() -> [Data?] {
        store.requestBodies()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let requestURL = request.url,
                  let (status, data) = Self.store.nextResponse(for: request) else {
                throw GitHubMockError.noResponse
            }
            guard let response = HTTPURLResponse(
                url: requestURL,
                statusCode: status,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            ) else {
                throw GitHubMockError.invalidResponse
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
// swiftlint:enable static_over_final_class

private final class GitHubMockResponseStore: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: [(Int, Data)]] = [:]
    private var recordedRequests: [URLRequest] = []
    private var recordedBodies: [Data?] = []

    func reset(_ responses: [String: [(Int, Data)]]) {
        lock.lock()
        defer { lock.unlock() }
        self.responses = responses
        recordedRequests = []
        recordedBodies = []
    }

    func nextResponse(for request: URLRequest) -> (Int, Data)? {
        lock.lock()
        defer { lock.unlock() }
        recordedRequests.append(request)
        recordedBodies.append(bodyData(from: request))
        guard let path = request.url?.path,
              var queued = responses[path],
              !queued.isEmpty else {
            return nil
        }
        let next = queued.removeFirst()
        responses[path] = queued
        return next
    }

    func requests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    func requestBodies() -> [Data?] {
        lock.lock()
        defer { lock.unlock() }
        return recordedBodies
    }

    private func bodyData(from request: URLRequest) -> Data? {
        if let httpBody = request.httpBody { return httpBody }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 1024)
        var body = Data()
        while stream.hasBytesAvailable {
            let count = buffer.withUnsafeMutableBufferPointer { bufferPointer in
                guard let baseAddress = bufferPointer.baseAddress else { return 0 }
                return stream.read(baseAddress, maxLength: bufferPointer.count)
            }
            if count <= 0 { break }
            body.append(contentsOf: buffer.prefix(count))
        }
        return body
    }
}

private enum GitHubMockError: Error {
    case noResponse
    case invalidResponse
}
