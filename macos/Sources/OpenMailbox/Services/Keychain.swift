import Foundation
import Security

/// Account passwords, kept in the login keychain like the mobile app keeps them in the secure store.
enum Keychain {
    private static let service = "\(AppInfo.identifier).account"

    private static func query(_ accountId: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountId,
        ]
    }

    static func save(_ secret: String, for accountId: String) throws {
        let data = Data(secret.utf8)
        let status = SecItemUpdate(query(accountId) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(accountId)
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Open Mailbox account password"
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    static func read(_ accountId: String) -> String? {
        var item = query(accountId)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ accountId: String) {
        SecItemDelete(query(accountId) as CFDictionary)
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
    }
}
