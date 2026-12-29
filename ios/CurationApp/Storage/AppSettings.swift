import Foundation
import Observation
import Security
import CurationCore

enum KeychainStore {
    private static let service = "com.curation.app"
    private static let account = "api_secret"

    static func readToken() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8)
        else { return "" }
        return token
    }

    static func saveToken(_ token: String) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        var insert = baseQuery
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }
}

@Observable
@MainActor
final class AppSettings {
    private enum Keys {
        static let baseURL = "curation.baseURL"
        static let forceProxy = "curation.forceProxy"
        static let isMuted = "curation.isMuted"
        static let videoFillMode = "curation.videoFillMode"
    }

    var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: Keys.baseURL) }
    }

    var apiToken: String {
        didSet { KeychainStore.saveToken(apiToken) }
    }

    var forceProxy: Bool {
        didSet { UserDefaults.standard.set(forceProxy, forKey: Keys.forceProxy) }
    }

    var isMuted: Bool {
        didSet { UserDefaults.standard.set(isMuted, forKey: Keys.isMuted) }
    }

    var videoFillMode: Bool {
        didSet { UserDefaults.standard.set(videoFillMode, forKey: Keys.videoFillMode) }
    }

    var configVersion: Int = 0

    init() {
        self.baseURLString = UserDefaults.standard.string(forKey: Keys.baseURL) ?? ""
        self.apiToken = KeychainStore.readToken()
        self.forceProxy = UserDefaults.standard.bool(forKey: Keys.forceProxy)
        self.videoFillMode = UserDefaults.standard.bool(forKey: Keys.videoFillMode)
        if UserDefaults.standard.object(forKey: Keys.isMuted) != nil {
            self.isMuted = UserDefaults.standard.bool(forKey: Keys.isMuted)
        } else {
            self.isMuted = true
        }
    }

    var normalizedBaseURL: URL? {
        MediaURLHelper.normalizeBaseURL(baseURLString)
    }

    var apiClient: APIClient? {
        guard let url = normalizedBaseURL else { return nil }
        return APIClient(baseURL: url, apiToken: apiToken)
    }

    func notifyConfigChanged() {
        configVersion &+= 1
    }
}
