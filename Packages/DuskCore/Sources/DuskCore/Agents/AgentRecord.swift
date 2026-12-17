// A subagent as the book keeps it and the side panel shows it (the original's agent threads:
// protocol/src/thread/name.rs, state/thread agents, `AgentPhase`): its name, who asked it,
// where it stands and what it does this moment.
import Foundation

/// How a subagent stands.
public enum AgentStatus: String, Codable, Sendable {
    /// Its provider loop runs.
    case working
    /// Messages wait for it and no slot is free (`Settings.maxAgentsAtWork`); it starts when
    /// another agent ends.
    case waiting
    /// It answered; a new message starts it again.
    case finished
    case failed
    /// The user, or a stop of the thread above it, stopped it.
    case stopped
    /// The app stopped while it worked; it never runs again by itself.
    case interrupted

    /// At work or about to be: counted against the limit.
    public var busy: Bool { self == .working || self == .waiting }
}

/// Where an agent says it is in its task (the original's `agent_state`).
public enum AgentPhase: String, Codable, Sendable, CaseIterable {
    case planning, executing, reviewing, done, paused
}

public struct AgentRecord: Codable, Sendable, Equatable, Identifiable {
    /// The agent's thread, as the model addresses it.
    public var id: String
    public var chat: Int64
    /// The agent that asked it; nil when the chat did.
    public var parent: String?
    /// What it is called, made from `id` (`AgentName`), such as Fable-3a.
    public var name: String
    /// The catalog agent it works as (`general` or an AGENT.md).
    public var agent: String
    /// Agents above it: 1 for one the chat asked.
    public var depth: Int
    /// The latest task or message it was given.
    public var task: String
    public var status: AgentStatus
    public var phase: AgentPhase
    /// What the agent said with its phase, in a few words.
    public var note: String
    /// Unix milliseconds.
    public var started: Int64
    public var finished: Int64?
    /// Tool calls it made, and tokens its requests used (input and output).
    public var calls: Int
    public var tokens: Int
    /// The `reasoning_effort` it thinks with; nil for the chat's.
    public var effort: String?
    /// The call it runs now; nil between calls (live only, never saved).
    public var current: Command?
    /// Its last answer, or what it wrote before it was stopped.
    public var answer: String

    private enum CodingKeys: String, CodingKey {
        case id, chat, parent, name, agent, depth, task, status, phase, note, started, finished, calls, tokens, effort, answer
    }

    public init(id: String, chat: Int64, parent: String?, agent: String, depth: Int, task: String, started: Int64,
                effort: String? = nil) {
        self.id = id
        self.chat = chat
        self.parent = parent
        name = AgentName.of(id)
        self.agent = agent
        self.depth = depth
        self.task = task
        status = .working
        phase = .planning
        note = ""
        self.started = started
        calls = 0
        tokens = 0
        self.effort = effort
        answer = ""
    }

    public var working: Bool { status == .working }
}

/// The name an agent goes by, made from its id so every screen shows the same one: a word
/// and two hex digits, such as Fable-3a (the original's `agent_name`).
public enum AgentName {
    static let words = ["Aster", "Beryl", "Cinder", "Dapple", "Ember", "Fable", "Glint", "Hollow"]

    public static func of(_ id: String) -> String {
        let seed = fnv1a(Array(id.utf8))
        let hex = String((seed >> 24) & 0xff, radix: 16)
        return words[Int(seed % UInt64(words.count))] + "-" + (hex.count == 1 ? "0" + hex : hex)
    }

    /// FNV-1a: stable across runs and builds. Not a defence against anyone.
    static func fnv1a(_ bytes: [UInt8]) -> UInt64 {
        bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }
}
