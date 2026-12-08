import Foundation
import AppKit

public struct GitHubDeviceCodeResponse: Codable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationUri: String
    public let expiresIn: Int
    public let interval: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationUri = "verification_uri"
        case expiresIn = "expires_in"
        case interval
    }
}

private struct GitHubOAuthTokenResponse: Codable {
    let accessToken: String?
    let tokenType: String?
    let scope: String?
    let error: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case scope, error
        case errorDescription = "error_description"
    }
}

public enum GitHubAuthError: Error, LocalizedError {
    case missingClientId
    case oauthError(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingClientId:
            return "Enter your GitHub OAuth App Client ID (with Device Flow enabled) or sign in with a Personal Access Token."
        case .oauthError(let msg):
            return msg
        case .invalidResponse:
            return "Unexpected response from GitHub OAuth."
        }
    }
}

public enum GitHubAuthService {
    private static let clientIdKey = "OneMac.GitHubOAuthClientId"

    public static func savedClientId() -> String {
        UserDefaults.standard.string(forKey: clientIdKey) ?? ""
    }

    public static func saveClientId(_ clientId: String) {
        UserDefaults.standard.set(clientId.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientIdKey)
    }

    public static func startDeviceFlow(
        clientId: String,
        scope: String = "repo read:org read:user user:email notifications workflow admin:public_key"
    ) async throws -> GitHubDeviceCodeResponse {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GitHubAuthError.missingClientId }
        saveClientId(trimmed)

        var req = URLRequest(url: URL(string: "https://github.com/login/device/code")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmed),
            URLQueryItem(name: "scope", value: scope)
        ]
        req.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        if let decoded = try? JSONDecoder().decode(GitHubDeviceCodeResponse.self, from: data) {
            return decoded
        }
        if let errResp = try? JSONDecoder().decode(GitHubOAuthTokenResponse.self, from: data) {
            throw GitHubAuthError.oauthError(errResp.errorDescription ?? errResp.error ?? "Device flow initialization failed")
        }
        throw GitHubAuthError.invalidResponse
    }

    public static func pollDeviceFlowToken(
        clientId: String,
        deviceCode: String,
        intervalSeconds: Int,
        expiresInSeconds: Int
    ) async throws -> String {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let deadline = Date().addingTimeInterval(TimeInterval(expiresInSeconds))
        var waitInterval = max(5, intervalSeconds)

        while Date() < deadline && !Task.isCancelled {
            try await Task.sleep(nanoseconds: UInt64(waitInterval) * 1_000_000_000)
            if Task.isCancelled { throw CancellationError() }

            var req = URLRequest(url: URL(string: "https://github.com/login/oauth/access_token")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

            var components = URLComponents()
            components.queryItems = [
                URLQueryItem(name: "client_id", value: trimmed),
                URLQueryItem(name: "device_code", value: deviceCode),
                URLQueryItem(name: "grant_type", value: "urn:ietf:params:oauth:grant-type:device_code")
            ]
            req.httpBody = components.percentEncodedQuery?.data(using: .utf8)

            let (data, _) = try await URLSession.shared.data(for: req)
            guard let resp = try? JSONDecoder().decode(GitHubOAuthTokenResponse.self, from: data) else {
                continue
            }

            if let token = resp.accessToken, !token.isEmpty {
                try GitHubKeychainStore.saveSecret(token, account: GitHubKeychainStore.oauthTokenAccount)
                return token
            }

            switch resp.error {
            case "authorization_pending":
                continue
            case "slow_down":
                waitInterval += 5
            case "expired_token":
                throw GitHubAuthError.oauthError("Device code expired. Start OAuth again.")
            case "access_denied":
                throw GitHubAuthError.oauthError("Authorization cancelled by user.")
            default:
                throw GitHubAuthError.oauthError(resp.errorDescription ?? resp.error ?? "OAuth failed")
            }
        }
        throw GitHubAuthError.oauthError("OAuth timed out.")
    }
}
