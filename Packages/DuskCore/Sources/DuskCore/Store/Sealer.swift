// Why stored records carry a MAC: the built-in shell runs commands inside the app process,
// so a command can rewrite any file of the app's sandbox, the database included. The key
// lives outside those files (the app keeps it in the Keychain), so a record changed by
// anything but the store no longer verifies.
import CryptoKit
import Foundation

/// HMAC-SHA256 over stored records with a 256-bit key the store never writes to disk.
///
/// A record is a name ("settings", "policy:<chat>", "project:<id>") and its stored fields.
/// The MAC covers the name, so a valid record cannot be copied to another chat or project.
///
/// Trust on first use: when the key was created by this launch (`adopting`), no stored
/// record can carry a MAC made with it — the database comes from a version before sealing,
/// or from a backup restored to another device, where the device-only key does not
/// follow. The store then seals whatever it finds, once. Later launches find the key and
/// verify. Something that only writes files cannot make the app create a new key.
public struct Sealer: Sendable {
    private let key: SymmetricKey
    /// The key is new: seal the stored records as they are instead of checking them.
    public let adopting: Bool

    /// nil unless `key` is 32 bytes.
    public init?(key: Data, adopting: Bool) {
        guard key.count == 32 else { return nil }
        self.key = SymmetricKey(data: key)
        self.adopting = adopting
    }

    /// The MAC of a record, as stored: lowercase hex.
    func seal(_ record: String, _ fields: [String]) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Self.encode(record, fields), using: key))
            .map { String(format: "%02x", $0) }.joined()
    }

    /// The stored MAC is the one of this record. Compares in constant time.
    func verify(_ mac: String?, _ record: String, _ fields: [String]) -> Bool {
        guard let mac, let code = Self.bytes(hex: mac) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: Self.encode(record, fields), using: key)
    }

    /// The canonical encoding: a version tag, the record name and every field, each as its
    /// UTF-8 byte count (8 bytes, big-endian) followed by the bytes. Lengths keep field
    /// boundaries unambiguous: ("ab", "c") and ("a", "bc") encode differently.
    static func encode(_ record: String, _ fields: [String]) -> Data {
        var data = Data()
        for part in ["dusk.seal.v1", record] + fields {
            let bytes = Data(part.utf8)
            withUnsafeBytes(of: UInt64(bytes.count).bigEndian) { data.append(contentsOf: $0) }
            data.append(bytes)
        }
        return data
    }

    private static func bytes(hex: String) -> Data? {
        let digits = Array(hex.utf8)
        guard digits.count == 64 else { return nil }
        var data = Data(capacity: 32)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = nibble(digits[index]), let low = nibble(digits[index + 1]) else { return nil }
            data.append(high << 4 | low)
        }
        return data
    }

    private static func nibble(_ digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
        default: nil
        }
    }
}

/// What a store found changed outside the app and replaced by its safe state.
public struct Tampering: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// The settings were reset to `Settings.default`: no endpoint, so nothing is sent anywhere.
    public static let settings = Tampering(rawValue: 1)
    /// A chat's context policy was reset to `Policy.default`.
    public static let policy = Tampering(rawValue: 2)
    /// A project was removed; its folder stays and its chats lose the attachment.
    public static let project = Tampering(rawValue: 4)
    /// A scheduled task was removed.
    public static let schedule = Tampering(rawValue: 8)
}
