import Foundation

/// `role` is "user" or "assistant". `detail` is a display-only tag, see Diagnostics
/// (`dusk.stats:<chars>:<tokens>:<model>`, `dusk.meter:<in>:<out>:<rest>`, `dusk.stopped`).
/// `elapsed` is milliseconds, nil for user messages and legacy rows. `actions` may be
/// missing in JSON and then decodes as empty. `created` is Unix milliseconds, nil for rows
/// from before v5 (iOS-only key).
public struct Message: Codable, Sendable, Equatable, Identifiable {
    public var role: String
    public var content: String
    public var detail: String
    public var elapsed: Int64?
    public var id: Int64
    public var pinned: Bool
    public var actions: [ActivityStep]
    public var created: Int64?

    public init(role: String, content: String, detail: String = "", elapsed: Int64? = nil,
                id: Int64 = 0, pinned: Bool = false, actions: [ActivityStep] = [], created: Int64? = nil) {
        self.role = role
        self.content = content
        self.detail = detail
        self.elapsed = elapsed
        self.id = id
        self.pinned = pinned
        self.actions = actions
        self.created = created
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
        created = try c.decodeIfPresent(Int64.self, forKey: .created)
    }
}
