import Foundation
import Security

enum KeychainError: Error {
    case unexpectedStatus(OSStatus)
}

@MainActor
final class KeychainService {
    #if targetEnvironment(macCatalyst) && CLUSTERLENS_PORTABLE
    // An ad-hoc signature has no development team's Keychain group. Never
    // silently fall back to a file or defaults for a connection string.
    static let sessionOnly = true
    private var credentials: [String: String] = [:]

    func save(_ value: String, account: String) throws { credentials[account] = value }
    func read(account: String) throws -> String? { credentials[account] }
    func delete(account: String) throws { credentials.removeValue(forKey: account) }
    #else
    static let sessionOnly = false

    private func identity(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.aekam.ClusterLens",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    func save(_ value: String, account: String) throws {
        let query = identity(account)
        let changes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: Data(value.utf8)
        ]
        // Leave the previous credential intact if a replacement fails.
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            let attributes = query.merging(changes) { _, new in new }
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    func read(account: String) throws -> String? {
        var query = identity(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.unexpectedStatus(status)
        }
        return value
    }

    func delete(account: String) throws {
        let status = SecItemDelete(identity(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
    #endif
}
