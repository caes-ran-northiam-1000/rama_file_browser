import AppKit
import Foundation
import Security

struct GitHubConnection: Equatable, Sendable {
    let accountLogin: String?

    init(accountLogin: String? = nil) {
        self.accountLogin = accountLogin
    }
}

struct GitHubCredential: Codable, Equatable, Sendable {
    let login: String
    let token: String
    let accountLogin: String?

    init(login: String, token: String, accountLogin: String? = nil) {
        self.login = login
        self.token = token
        self.accountLogin = accountLogin
    }
}

struct GitHubDeviceAuthorization: Sendable {
    fileprivate let deviceCode: String
    let userCode: String
    let verificationURL: URL
    fileprivate let expiresIn: Int
    fileprivate let interval: Int
}

enum GitHubConnectionError: LocalizedError {
    case invalidResponse
    case httpStatus(Int, String)
    case authorizationError(String, String)
    case expired
    case denied
    case unexpectedScope
    case credentialUnavailable
    case keychain(OSStatus)
    case appExecutableUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "GitHub returned an invalid response."
        case .httpStatus(let status, let message):
            return "GitHub request failed (\(status)): \(message)"
        case .authorizationError(let code, let message):
            return "GitHub authorization failed (\(code)): \(message)"
        case .expired:
            return "The GitHub device code expired. Start the connection again."
        case .denied:
            return "GitHub authorization was denied."
        case .unexpectedScope:
            return "GitHub returned permissions other than public_repo and read:user. Review the OAuth grant in GitHub settings, then reconnect."
        case .credentialUnavailable:
            return "The GitHub credential is unavailable in Keychain."
        case .keychain(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown Keychain error."
            return "Could not access the GitHub credential in Keychain: \(message)"
        case .appExecutableUnavailable:
            return "Could not locate the app executable for GitHub remote authentication."
        }
    }
}

private struct DeviceCodeResponse: Decodable {
    let deviceCode: String?
    let userCode: String?
    let verificationURL: URL?
    let expiresIn: Int?
    let interval: Int?
    let error: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURL = "verification_uri"
        case expiresIn = "expires_in"
        case interval
        case error
        case errorDescription = "error_description"
    }
}

private struct AccessTokenResponse: Decodable {
    let accessToken: String?
    let scope: String?
    let error: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case scope
        case error
        case errorDescription = "error_description"
    }
}

private struct ErrorResponse: Decodable {
    let message: String
}

private struct AuthenticatedUserResponse: Decodable {
    let login: String
}

enum GitHubCredentialStore {
    private static let service = "com.rama.rbwm.github"
    private static let account = "oauth"

    static func currentConnection() throws -> GitHubConnection? {
        guard let credential = try credential() else { return nil }
        guard !credential.token.isEmpty else { throw GitHubConnectionError.credentialUnavailable }
        return GitHubConnection(accountLogin: credential.accountLogin)
    }

    static func credential() throws -> GitHubCredential? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw GitHubConnectionError.keychain(status)
        }
        return try JSONDecoder().decode(GitHubCredential.self, from: data)
    }

    static func save(_ credential: GitHubCredential) throws {
        let data = try JSONEncoder().encode(credential)
        let key: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update = SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let add = SecItemAdd(item as CFDictionary, nil)
            guard add == errSecSuccess else { throw GitHubConnectionError.keychain(add) }
        } else if update != errSecSuccess {
            throw GitHubConnectionError.keychain(update)
        }
    }

    static func remove() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GitHubConnectionError.keychain(status)
        }
    }
}

actor GitHubOAuthService {
    static let clientID = "Ov23lilkH31EyPRiMNkG"

    private let session: URLSession
    private let saveCredential: @Sendable (GitHubCredential) throws -> Void

    init(
        session: URLSession = .shared,
        saveCredential: @escaping @Sendable (GitHubCredential) throws -> Void = {
            try GitHubCredentialStore.save($0)
        }
    ) {
        self.session = session
        self.saveCredential = saveCredential
    }

    func requestDeviceAuthorization() async throws -> GitHubDeviceAuthorization {
        let data = try await postForm(
            to: "https://github.com/login/device/code",
            fields: [
                "client_id": Self.clientID,
                "scope": "public_repo read:user"
            ]
        )
        let response = try JSONDecoder().decode(DeviceCodeResponse.self, from: data)
        if let error = response.error {
            throw GitHubConnectionError.authorizationError(error, response.errorDescription ?? error)
        }
        guard let deviceCode = response.deviceCode,
              let userCode = response.userCode,
              let verificationURL = response.verificationURL,
              verificationURL.scheme == "https",
              verificationURL.host == "github.com",
              let expiresIn = response.expiresIn else {
            throw GitHubConnectionError.invalidResponse
        }
        return GitHubDeviceAuthorization(
            deviceCode: deviceCode,
            userCode: userCode,
            verificationURL: verificationURL,
            expiresIn: expiresIn,
            interval: max(response.interval ?? 5, 1)
        )
    }

    func authorize(_ device: GitHubDeviceAuthorization) async throws -> GitHubConnection {
        var interval = device.interval
        let expiration = Date().addingTimeInterval(TimeInterval(device.expiresIn))
        while Date() < expiration {
            try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            try Task.checkCancellation()
            let data = try await postForm(
                to: "https://github.com/login/oauth/access_token",
                fields: [
                    "client_id": Self.clientID,
                    "device_code": device.deviceCode,
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
                ]
            )
            let response = try JSONDecoder().decode(AccessTokenResponse.self, from: data)
            if let error = response.error {
                switch error {
                case "authorization_pending":
                    continue
                case "slow_down":
                    interval += 5
                    continue
                case "expired_token":
                    throw GitHubConnectionError.expired
                case "access_denied":
                    throw GitHubConnectionError.denied
                default:
                    throw GitHubConnectionError.authorizationError(
                        error,
                        response.errorDescription ?? error
                    )
                }
            }
            guard let token = response.accessToken else { throw GitHubConnectionError.invalidResponse }
            let grantedScopes = Set(
                (response.scope ?? "").split { $0 == " " || $0 == "," }.map(String.init)
            )
            guard grantedScopes == Set(["public_repo", "read:user"]) else {
                throw GitHubConnectionError.unexpectedScope
            }
            let accountLogin = try await fetchAccountLogin(token: token)
            try saveCredential(
                GitHubCredential(login: "x-access-token", token: token, accountLogin: accountLogin)
            )
            return GitHubConnection(accountLogin: accountLogin)
        }
        throw GitHubConnectionError.expired
    }

    private func postForm(to endpoint: String, fields: [String: String]) async throws -> Data {
        guard let url = URL(string: endpoint) else { throw GitHubConnectionError.invalidResponse }
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let body = components.percentEncodedQuery?.data(using: .utf8) else {
            throw GitHubConnectionError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await send(request)
    }

    private func fetchAccountLogin(token: String) async throws -> String {
        guard let url = URL(string: "https://api.github.com/user") else {
            throw GitHubConnectionError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("NorthPole-Git-Operations-App", forHTTPHeaderField: "User-Agent")
        let data = try await send(request)
        let user = try JSONDecoder().decode(AuthenticatedUserResponse.self, from: data)
        let login = user.login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !login.isEmpty else { throw GitHubConnectionError.invalidResponse }
        return login
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GitHubConnectionError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data).message)
                ?? "The server returned an error."
            throw GitHubConnectionError.httpStatus(httpResponse.statusCode, message)
        }
        return data
    }

}

enum GitHubGitAskPass {
    private static let modeKey = "RBWM_GITHUB_ASKPASS"
    private static let credentialHelperModeArgument = "--rbwm-github-credential-helper"
    private static let credentialHelperConfigKey = "credential.https://github.com.helper"

    static func configure(arguments: inout [String]) throws {
        guard let credential = try GitHubCredentialStore.credential() else { return }
        guard !credential.token.isEmpty else { throw GitHubConnectionError.credentialUnavailable }
        guard let executablePath = Bundle.main.executableURL?.path else {
            throw GitHubConnectionError.appExecutableUnavailable
        }
        arguments.insert(contentsOf: credentialHelperArguments(executablePath: executablePath), at: 0)
    }

    static func credentialHelperArguments(executablePath: String) -> [String] {
        let helperCommand = "!\(shellQuoted(executablePath)) \(credentialHelperModeArgument)"
        return [
            "-c", "\(credentialHelperConfigKey)=",
            "-c", "\(credentialHelperConfigKey)=\(helperCommand)"
        ]
    }

    static func handleIfRequested() {
        if let argumentIndex = CommandLine.arguments.firstIndex(of: credentialHelperModeArgument) {
            let action = CommandLine.arguments.dropFirst(argumentIndex + 1).first ?? ""
            handleCredentialHelper(action: action)
        }
        guard ProcessInfo.processInfo.environment[modeKey] == "1" else { return }
        let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
        do {
            guard let credential = try GitHubCredentialStore.credential(),
                  let answer = answer(to: prompt, credential: credential) else {
                throw GitHubConnectionError.credentialUnavailable
            }
            print(answer)
            fflush(stdout)
            exit(EXIT_SUCCESS)
        } catch {
            fputs("GitHub credential helper failed: \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    private static func handleCredentialHelper(action: String) -> Never {
        guard action == "get" else { exit(EXIT_SUCCESS) }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        do {
            guard let credential = try GitHubCredentialStore.credential() else {
                throw GitHubConnectionError.credentialUnavailable
            }
            guard let answer = credentialHelperAnswer(action: action, input: input, credential: credential) else {
                exit(EXIT_SUCCESS)
            }
            print(answer, terminator: "")
            fflush(stdout)
            exit(EXIT_SUCCESS)
        } catch {
            fputs("GitHub credential helper failed: \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    static func credentialHelperAnswer(
        action: String,
        input: Data,
        credential: GitHubCredential
    ) -> String? {
        guard action == "get" else { return nil }
        guard let inputString = String(data: input, encoding: .utf8) else { return nil }
        var fields: [String: String] = [:]
        for field in inputString.split(whereSeparator: \.isNewline) {
            guard let separator = field.firstIndex(of: "=") else { continue }
            fields[String(field[..<separator])] = String(field[field.index(after: separator)...])
        }
        guard fields["protocol"]?.lowercased() == "https",
              let host = fields["host"],
              let components = URLComponents(string: "https://\(host)"),
              components.host?.lowercased() == "github.com",
              components.port == nil || components.port == 443 else {
            return nil
        }
        let username = credential.accountLogin ?? credential.login
        return "username=\(username)\npassword=\(credential.token)\n\n"
    }

    static func answer(to prompt: String, credential: GitHubCredential) -> String? {
        let normalizedPrompt = prompt.lowercased()
        let urlCandidates = prompt.split {
            $0.isWhitespace || $0 == "'" || $0 == "\""
        }
        let targetsGitHub = urlCandidates.contains { candidate in
            guard let components = URLComponents(string: String(candidate)) else { return false }
            return components.scheme?.lowercased() == "https"
                && components.host?.lowercased() == "github.com"
        }
        guard targetsGitHub else { return nil }
        if normalizedPrompt.contains("username") { return credential.login }
        if normalizedPrompt.contains("password") { return credential.token }
        return nil
    }

    private static func shellQuoted(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
