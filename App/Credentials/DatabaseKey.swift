import DuskCore
import Foundation
import Security

/// The key that seals the database's security-relevant records (`Sealer`): 256 random
/// bits, created on the first launch that needs it and kept in the Keychain.
///
/// That first launch is the trust-on-first-use step: the store seals the records it finds
/// (`Sealer.adopting`). It happens once per device: after an upgrade from a version before
/// sealing, or when a backup is restored to another device, where this device-only item
/// does not follow. A command that only writes files cannot remove the item, so it
/// cannot make the app adopt what it wrote.
struct DatabaseKey: Sendable {
    var item = KeychainItem(service: "duskcode.integrity.v1", account: "database")

    enum Failure: Error {
        case random(OSStatus)
        case malformed
    }

    /// The sealer for this launch. Throws when the Keychain cannot be read, so the
    /// database stays closed rather than being opened with a key that would reset it.
    func sealer() throws -> Sealer {
        if let stored = try item.read() { return try Self.sealer(stored, adopting: false) }
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, 32, base)
        }
        guard status == errSecSuccess else { throw Failure.random(status) }
        if try item.add(key) { return try Self.sealer(key, adopting: true) }
        // Another opener created it first: use that one.
        guard let stored = try item.read() else { throw KeychainItem.Failure.keychain(errSecItemNotFound) }
        return try Self.sealer(stored, adopting: false)
    }

    private static func sealer(_ key: Data, adopting: Bool) throws -> Sealer {
        guard let sealer = Sealer(key: key, adopting: adopting) else { throw Failure.malformed }
        return sealer
    }
}
