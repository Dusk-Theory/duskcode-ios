import DuskCore
import Foundation
import Security

/// The provider key as versions before `KeychainSecretStore` kept it: one item of service
/// `duskcode.provider.v1`, account = endpoint. Only read once, to move the key over.
struct ProviderVault: Sendable {
    var service = "duskcode.provider.v1"

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    /// Move the key saved for `endpoint` into `secrets` under `name`, then remove every
    /// item of this store. nil when there was none for that endpoint.
    func adopt(endpoint: String, into secrets: any SecretStore, name: String) throws -> String? {
        var query = base
        query[kSecAttrAccount as String] = endpoint
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        let key = status == errSecSuccess ? (result as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
        if let key, !key.isEmpty { try secrets.save(key, name: name, endpoint: endpoint) }
        try clear()
        return key
    }

    func clear() throws {
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretFailure.store(status) }
    }
}
