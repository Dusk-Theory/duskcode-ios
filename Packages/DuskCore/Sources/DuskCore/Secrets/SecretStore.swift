// Where secrets live: the protocol, the binding of a secret to its endpoint, and a store in
// memory for tests. The app's store is the Keychain (`KeychainSecretStore`).
import CryptoKit
import Foundation

/// Why a secret could not be read or written.
public enum SecretFailure: Error, Sendable, Equatable {
    /// The secret was saved for another endpoint; it is never handed to this one.
    case boundElsewhere
    /// The platform store refused, with its status code.
    case store(Int32)
}

/// Secrets by name, each bound to the endpoint it was saved for.
///
/// Names are `provider/<profile id>`. A secret comes back only for the endpoint it was
/// saved with, so a profile whose endpoint changed (or a forged one) never receives the
/// key of another server. Values are never logged; implementations keep them out of
/// errors too.
public protocol SecretStore: Sendable {
    /// The secret saved under `name` for exactly `endpoint`; nil when there is none.
    /// Throws `SecretFailure.boundElsewhere` when it was saved for another endpoint.
    func secret(_ name: String, endpoint: String) throws -> String?
    /// Save or replace the secret under `name`, bound to `endpoint`.
    func save(_ secret: String, name: String, endpoint: String) throws
    /// Remove one secret; nothing happens when it is missing.
    func delete(_ name: String) throws
    /// The names of every stored secret, sorted. Values stay where they are.
    func names() throws -> [String]
    /// Remove every secret.
    func deleteAll() throws
}

/// How a secret is bound to its endpoint: SHA-256 of the endpoint without trailing
/// slashes, as lowercase hex. Kept beside the secret instead of the endpoint itself.
public enum SecretBinding {
    public static func digest(_ endpoint: String) -> String {
        var text = Substring(endpoint.trimmingCharacters(in: .whitespacesAndNewlines))
        while text.hasSuffix("/") { text = text.dropLast() }
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The secret name of a provider profile.
    public static func provider(_ id: String) -> String { "provider/\(id)" }
}

/// A `SecretStore` in memory, for tests and previews.
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: (secret: String, binding: String)] = [:]

    public init() {}

    public func secret(_ name: String, endpoint: String) throws -> String? {
        try lock.withLock {
            guard let item = items[name] else { return nil }
            guard item.binding == SecretBinding.digest(endpoint) else { throw SecretFailure.boundElsewhere }
            return item.secret
        }
    }

    public func save(_ secret: String, name: String, endpoint: String) throws {
        lock.withLock { items[name] = (secret, SecretBinding.digest(endpoint)) }
    }

    public func delete(_ name: String) throws {
        _ = lock.withLock { items.removeValue(forKey: name) }
    }

    public func names() throws -> [String] {
        lock.withLock { items.keys.sorted() }
    }

    public func deleteAll() throws {
        lock.withLock { items.removeAll() }
    }
}
