import Foundation

public enum GitHubKeychainStore {
    public static let defaultService = "com.onemac.github"
    private static let service = defaultService
    public static let oauthTokenAccount = "github-oauth-token"
    public static let aiApiKeyAccount = "ai-assistant-api-key"

    private static let savedAccountsKey = "OneMac.GitHubSavedAccounts"
    private static let activeAccountKey = "OneMac.GitHubActiveAccountLogin"

    public static func saveSecret(_ value: String, account: String, service: String = defaultService) throws {
        try OneMacKeychain.saveSecret(value, service: service, account: account)
    }

    public static func loadSecret(account: String, service: String = defaultService) -> String? {
        OneMacKeychain.loadSecret(service: service, account: account)
    }

    public static func deleteSecret(account: String, service: String = defaultService) {
        OneMacKeychain.deleteSecret(service: service, account: account)
    }

    public static func oauthTokenAccount(for login: String) -> String {
        "github-oauth-token.\(login.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    public static func saveAccountToken(_ token: String, for login: String, service: String = defaultService) throws {
        try saveSecret(token, account: oauthTokenAccount(for: login), service: service)
    }

    public static func loadAccountToken(for login: String, service: String = defaultService) -> String? {
        loadSecret(account: oauthTokenAccount(for: login), service: service)
    }

    public static func deleteAccountToken(for login: String, service: String = defaultService) {
        deleteSecret(account: oauthTokenAccount(for: login), service: service)
    }

    public static func loadSavedAccounts(defaults: UserDefaults = .standard) -> [GitHubSavedAccount] {
        guard let data = defaults.data(forKey: savedAccountsKey),
              let decoded = try? JSONDecoder().decode([GitHubSavedAccount].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func saveSavedAccounts(_ accounts: [GitHubSavedAccount], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        defaults.set(data, forKey: savedAccountsKey)
    }

    public static func loadActiveAccountLogin(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: activeAccountKey)
    }

    public static func saveActiveAccountLogin(_ login: String?, defaults: UserDefaults = .standard) {
        if let login, !login.isEmpty {
            defaults.set(login, forKey: activeAccountKey)
        } else {
            defaults.removeObject(forKey: activeAccountKey)
        }
    }
}
