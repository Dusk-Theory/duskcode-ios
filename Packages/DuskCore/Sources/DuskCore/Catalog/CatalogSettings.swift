// Which skills and agents are on (Settings › Agent › Skills and Agents). The record is part
// of the sealed settings, so a switch cannot be flipped by writing a file.
import CryptoKit
import Foundation

/// The switches of the catalog, stored in `Settings.catalog`.
///
/// Built-in nodes are on unless switched off. The user's own nodes are on only while their
/// node file is the one the user approved: importing, editing in the app and switching on
/// record the file's SHA-256 here. The built-in shell runs in the app's process and can
/// rewrite any file of the sandbox, so a SKILL.md or AGENT.md changed by anything else (a
/// command the model ran, say) no longer matches and stays off until the user looks at it
/// and switches it on again. A switch never changes what a node may do: its tools are
/// always within the asking chat's.
public struct CatalogSettings: Codable, Sendable, Equatable {
    /// Built-in nodes switched off, by `CatalogNode.id` ("skill/spike", "agent/general").
    public var off: [String]
    /// The user's nodes that are on, by id, with the SHA-256 (lowercase hex) of the node
    /// file as approved.
    public var approved: [String: String]

    public init(off: [String] = [], approved: [String: String] = [:]) {
        self.off = off
        self.approved = approved
    }

    public static let `default` = CatalogSettings()

    /// The most switches of each kind.
    static let limit = 256

    /// `dusk.invalid_limits` for too many entries, an id that is not `skill/<name>` or
    /// `agent/<name>`, or a hash that is not 64 hex digits.
    public func validate() throws {
        guard off.count <= Self.limit, approved.count <= Self.limit,
              off.allSatisfy(Self.validID), approved.keys.allSatisfy(Self.validID),
              approved.values.allSatisfy(Self.validHash) else { throw DuskError.invalidLimits }
    }

    /// Whether `node` is on: a built-in one unless switched off, the user's own only while
    /// `fingerprint` (of its file now) is the approved one.
    func isOn(_ id: String, builtIn: Bool, fingerprint: String?) -> Bool {
        builtIn ? !off.contains(id) : fingerprint != nil && approved[id] == fingerprint
    }

    /// The SHA-256 of a node file, as stored here.
    public static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func validID(_ id: String) -> Bool {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && CatalogNode.Kind(rawValue: String(parts[0])) != nil
            && CatalogNode.validName(String(parts[1]))
    }

    private static func validHash(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
        }
    }
}
