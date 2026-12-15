import Foundation
import Security

/// One generic-password item of the app, readable after first unlock (so a background run
/// can use it) and never synced or restored to another device; the conventions of
/// `ProviderVault`.
///
/// What a command must not be able to change lives here: built-in shell commands run in
/// the app process and can rewrite every file of the sandbox, the UserDefaults plist and
/// the database included, but not the Keychain.
struct KeychainItem: Sendable {
    let service: String
    let account: String

    enum Failure: Error {
        case keychain(OSStatus)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// The stored bytes, nil when there is no item.
    func read() throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.keychain(status) }
        return data
    }

    /// Store `data`, replacing what was there.
    func write(_ data: Data) throws {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            guard try add(data) else { throw Failure.keychain(errSecDuplicateItem) }
            return
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// Store `data` unless an item exists. false when one did: nothing was changed.
    func add(_ data: Data) throws -> Bool {
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { return false }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        return true
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }
}
