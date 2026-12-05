import Foundation
import Security

/// API keys live in the Keychain (never in UserDefaults), one per provider.
public struct APIKeyStore: Sendable {
    /// Posted after a key is saved or removed, so views that depend on one can update.
    public static let didChangeNotification = Notification.Name("RouteFM.APIKeyStore.didChange")

    let service: String

    public init(service: String = "com.redsoft.routefm.ai") {
        self.service = service
    }

    public func key(for provider: AIProvider) -> String? {
        var query = baseQuery(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public func save(_ key: String, for provider: AIProvider) throws {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let status = SecItemUpdate(baseQuery(provider) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery(provider)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        } else if status != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func delete(for provider: AIProvider) {
        SecItemDelete(baseQuery(provider) as CFDictionary)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func baseQuery(_ provider: AIProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
    }
}
