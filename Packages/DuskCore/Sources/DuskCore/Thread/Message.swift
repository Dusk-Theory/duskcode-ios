// Port of bridge/src/main/kotlin/dev/duskcode/bridge/Contract.kt and the serde types in
// native/src/{bridge.rs,databases/,changes.rs,markdown.rs,context.rs,provider/mod.rs}.
// Field names and meaning are identical to Android. `Long` is `Int64`, `Int` is `Int`.
//
// JSON: keys are the property names (camelCase). Optional values are omitted when nil on
// encode and accepted as missing or `null` on decode.
import Foundation

/// `role` is "user" or "assistant". `detail` is a display-only tag, see Diagnostics
/// (`dusk.stats:<chars>:<tokens>:<model>`, `dusk.meter:<in>:<out>:<rest>`, `dusk.stopped`).
/// `elapsed` is milliseconds, nil for user messages and legacy rows.
public struct Message: Codable, Sendable, Equatable, Identifiable {
    public var role: String
    public var content: String
    public var detail: String
    public var elapsed: Int64?
    public var id: Int64
    public var pinned: Bool
    public var actions: [ActivityStep]

    public init(role: String, content: String, detail: String = "", elapsed: Int64? = nil,
                id: Int64 = 0, pinned: Bool = false, actions: [ActivityStep] = []) {
        self.role = role
        self.content = content
        self.detail = detail
        self.elapsed = elapsed
        self.id = id
        self.pinned = pinned
        self.actions = actions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        detail = try c.decode(String.self, forKey: .detail)
        elapsed = try c.decodeIfPresent(Int64.self, forKey: .elapsed)
        id = try c.decode(Int64.self, forKey: .id)
        pinned = try c.decode(Bool.self, forKey: .pinned)
        actions = try c.decodeIfPresent([ActivityStep].self, forKey: .actions) ?? []
    }
}
