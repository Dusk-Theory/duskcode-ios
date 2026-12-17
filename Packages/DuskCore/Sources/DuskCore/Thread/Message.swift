import Foundation

/// `role` is "user", "assistant", "job" (`Message.job`: what a finished background job
/// left for its chat) or "agent" (`Message.agent`: what a subagent wrote to it); the last two
/// go to the model as user messages. `detail` is a display-only tag, see Diagnostics
/// (`dusk.stats:<chars>:<tokens>:<model>`, `dusk.meter:<in>:<out>:<rest>`, `dusk.stopped`).
/// `elapsed` is milliseconds, nil for user messages and legacy rows. `actions` may be
/// missing in JSON and then decodes as empty. `created` is Unix milliseconds, nil for rows
/// from before v5 (iOS-only key). `attachments` are the files sent with a user message
/// (iOS-only key, omitted when empty).
public struct Message: Codable, Sendable, Equatable, Identifiable {
    /// The role of a background job's message (`JobResult` reads its content).
    public static let job = "job"
    /// The role of a message from one of the chat's subagents (`AgentLetter.Read` reads it).
    public static let agent = "agent"

    /// What the app hands the model for someone else (a job, an agent): sent as a user
    /// message, never the user's own words.
    public var isMail: Bool { role == Self.job || role == Self.agent }

    public var role: String
    public var content: String
    public var detail: String
    public var elapsed: Int64?
    public var id: Int64
    public var pinned: Bool
    public var actions: [ActivityStep]
    public var created: Int64?
    public var attachments: [Attachment]

    private enum CodingKeys: String, CodingKey {
        case role, content, detail, elapsed, id, pinned, actions, created, attachments
    }

    public init(role: String, content: String, detail: String = "", elapsed: Int64? = nil,
                id: Int64 = 0, pinned: Bool = false, actions: [ActivityStep] = [], created: Int64? = nil,
                attachments: [Attachment] = []) {
        self.role = role
        self.content = content
        self.detail = detail
        self.elapsed = elapsed
        self.id = id
        self.pinned = pinned
        self.actions = actions
        self.created = created
        self.attachments = attachments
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
        attachments = try c.decodeIfPresent([Attachment].self, forKey: .attachments) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role)
        try c.encode(content, forKey: .content)
        try c.encode(detail, forKey: .detail)
        try c.encodeIfPresent(elapsed, forKey: .elapsed)
        try c.encode(id, forKey: .id)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(actions, forKey: .actions)
        try c.encodeIfPresent(created, forKey: .created)
        if !attachments.isEmpty { try c.encode(attachments, forKey: .attachments) }
    }
}
