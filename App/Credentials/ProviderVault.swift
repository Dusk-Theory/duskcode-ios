import Foundation
import Security

/// The provider key in the Keychain.
/// One item at most, bound to the endpoint it was saved for, readable after first unlock so
/// a background run can reconnect, and never synced or restored to another device.
struct ProviderVault: Sendable {
    var service = "duskcode.provider.v1"

    enum Failure: Error {
        case missing
        case keychain(OSStatus)
    }

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    func save(endpoint: String, key: String) throws {
        try clear()
        var item = base
        item[kSecAttrAccount as String] = endpoint
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// The key saved for exactly this endpoint.
    func restore(endpoint: String) throws -> String {
        var query = base
        query[kSecAttrAccount as String] = endpoint
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { throw Failure.missing }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw Failure.keychain(status)
        }
        return key
    }

    func clear() throws {
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }
}
