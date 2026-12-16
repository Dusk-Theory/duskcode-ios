// Provider keys and other secrets in the Keychain, each bound to the endpoint it was saved
// for (`SecretStore`). Replaces the single-item `ProviderVault`.
import DuskCore
import DuskShell
import Foundation
import Security

/// Generic-password items of service `duskcode.secret.v2`, account = the secret's name,
/// `kSecAttrGeneric` = the endpoint digest (`SecretBinding`). Readable after first unlock
/// (a background run needs the key), never synchronized, never restored to another device.
struct KeychainSecretStore: SecretStore {
    var service = "duskcode.secret.v2"

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    private func query(_ name: String) -> [String: Any] {
        var query = base
        query[kSecAttrAccount as String] = name
        return query
    }

    func secret(_ name: String, endpoint: String) throws -> String? {
        var query = query(name)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item = result as? [String: Any], let data = item[kSecValueData as String] as? Data,
              let secret = String(data: data, encoding: .utf8) else { throw SecretFailure.store(status) }
        let binding = (item[kSecAttrGeneric as String] as? Data).flatMap { String(data: $0, encoding: .utf8) }
        guard binding == SecretBinding.digest(endpoint) else { throw SecretFailure.boundElsewhere }
        return secret
    }

    func save(_ secret: String, name: String, endpoint: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(secret.utf8),
            kSecAttrGeneric as String: Data(SecretBinding.digest(endpoint).utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(name) as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw SecretFailure.store(status) }
        let added = SecItemAdd(query(name).merging(attributes) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw SecretFailure.store(added) }
    }

    func delete(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretFailure.store(status) }
    }

    func names() throws -> [String] {
        var query = base
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw SecretFailure.store(status) }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    func deleteAll() throws {
        let status = SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretFailure.store(status) }
    }
}

/// Keychain items outlive the app: deleting it leaves them behind. A fresh install (no
/// marker and no database yet) removes what an earlier install left, so a reinstalled app
/// never starts with old keys or a mode an earlier install chose, and starts in Full access:
/// the agent is useful from the first message. An install that already has its data keeps
/// its mode, a missing one being Manual approve.
enum InstallMarker {
    static let key = "install_id"

    /// Call once at launch, before anything reads the Keychain.
    static func purgeLeftovers(database: String, defaults: UserDefaults = .standard,
                               secrets: KeychainSecretStore = KeychainSecretStore(),
                               preferences: ProtectedPreferences = ProtectedPreferences(),
                               vault: ProviderVault = ProviderVault()) {
        guard defaults.string(forKey: key) == nil else { return }
        // An upgrade from a version before the marker has its database: keep its items.
        if !FileManager.default.fileExists(atPath: database) {
            try? secrets.deleteAll()
            try? vault.clear()
            try? preferences.clear()
            // A failed write leaves the safe default, Manual approve.
            try? preferences.set(CommandMode.bypass.id, for: .commandMode)
        }
        defaults.set(UUID().uuidString, forKey: key)
    }
}
