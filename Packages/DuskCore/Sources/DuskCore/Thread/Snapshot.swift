// The UI state and the two local merges after an incremental reply (`submit`, `poll`).
//
// JSON of the core's value types, this one and those it holds: keys are the property names
// (camelCase) and mean what they mean on Android, whose `Long` is `Int64` here. Optional
// values are omitted when nil on encode and accepted as missing or `null` on decode.
// SnapshotTests pins the keys.
import Foundation

/// Everything the UI shows. Built by `Engine.execute`.
public struct Snapshot: Codable, Sendable, Equatable {
    /// The selected chat.
    public var active: Int64
    public var projects: [Project]
    /// Context policy of the active chat.
    public var policy: Policy
    /// All chats, most recently used first.
    public var chats: [Chat]
    /// Transcript of the active chat.
    public var messages: [Message]
    public var settings: Settings
    /// Estimate for the active chat with an empty draft; `live` is set while its turn runs.
    public var usage: Usage
    /// A provider is connected in this process.
    public var remote: Bool
    /// The engine holds an API key. The key itself is never part of a snapshot.
    public var hasKey: Bool
    /// The chat whose turn is running, if any. Only one turn runs at a time.
    public var generating: Int64?
    /// Streamed text of the running turn; empty unless `active == generating`.
    public var partial: String
    /// Milliseconds since the running turn started, 0 when idle.
    public var elapsed: Int64
    /// The command the running turn waits on.
    public var command: Command?
    /// A diagnostic from the turn that just ended ("dusk.…" or provider text).
    public var error: String?
    /// The active chat's task board; nil when it is empty (iOS-only key).
    public var tasks: [AgentTask]?
    /// Scheduled tasks, soonest first; nil when there are none (iOS-only key).
    public var schedules: [Schedule]?
    /// Scheduled tasks that came due while the app was away; nil when none (iOS-only key).
    public var away: [AwayRun]?

    public init(active: Int64, projects: [Project] = [], policy: Policy = .default, chats: [Chat] = [],
                messages: [Message] = [], settings: Settings = .default, usage: Usage = Usage(),
                remote: Bool = false, hasKey: Bool = false, generating: Int64? = nil, partial: String = "",
                elapsed: Int64 = 0, command: Command? = nil, error: String? = nil, tasks: [AgentTask]? = nil,
                schedules: [Schedule]? = nil, away: [AwayRun]? = nil) {
        self.active = active
        self.projects = projects
        self.policy = policy
        self.chats = chats
        self.messages = messages
        self.settings = settings
        self.usage = usage
        self.remote = remote
        self.hasKey = hasKey
        self.generating = generating
        self.partial = partial
        self.elapsed = elapsed
        self.command = command
        self.error = error
        self.tasks = tasks
        self.schedules = schedules
        self.away = away
    }
}

extension Snapshot {
    public func project(for chat: Int64?) -> Project? {
        guard let id = chats.first(where: { $0.id == chat })?.project else { return nil }
        return projects.first { $0.id == id }
    }

    /// Project of the active chat.
    public var project: Project? { project(for: active) }
    /// Where the turn starts commands, even when another chat is on screen. Only saved
    /// session folders are in the workspace. A missing chat or project has no known root.
    public func root(for id: Int64) -> String? {
        guard let chat = chats.first(where: { $0.id == id }) else { return nil }
        if let project = chat.project { return projects.first { $0.id == project }?.path }
        return chat.temporary ? "" : chat.folder ?? ""
    }

    /// Where the active chat's commands run, defaulting to the workspace.
    public var root: String { root(for: active) ?? "" }
    /// The active chat lives in memory only.
    public var temporary: Bool { active < 0 }
}

/// Reply to an incremental tool result: just the new step, so a long turn does not reload
/// the transcript after every command.
public struct Receipt: Codable, Sendable, Equatable {
    public var chat: Int64
    public var message: Int64
    public var live: Int
    public var action: ActivityStep

    public init(chat: Int64, message: Int64, live: Int, action: ActivityStep) {
        self.chat = chat
        self.message = message
        self.live = live
        self.action = action
    }
}

/// Cheap state of the running turn.
public struct TurnProgress: Codable, Sendable, Equatable {
    /// Chat of the turn.
    public var chat: Int64
    /// Tokens of tool traffic in the working window.
    public var live: Int
    /// All text streamed so far in this turn.
    public var partial: String
    /// Milliseconds since the turn started, as of this update.
    public var elapsed: Int64
    /// The command the turn waits on, with `root` and `message` filled.
    public var command: Command?

    public init(chat: Int64, live: Int = 0, partial: String = "", elapsed: Int64 = 0, command: Command? = nil) {
        self.chat = chat
        self.live = live
        self.partial = partial
        self.elapsed = elapsed
        self.command = command
    }
}

extension Snapshot {
    /// Append the recorded step and clear the pending command.
    public func applying(_ receipt: Receipt) -> Snapshot {
        var next = self
        next.command = nil
        guard receipt.chat == active else { return next }
        next.usage.live = receipt.live
        if let index = next.messages.firstIndex(where: { $0.id == receipt.message }) {
            next.messages[index].actions.append(receipt.action)
        }
        return next
    }

    /// Take the cheap state of the running turn.
    public func applying(_ progress: TurnProgress) -> Snapshot {
        var next = self
        let watching = active == generating
        next.partial = watching ? progress.partial : ""
        next.elapsed = progress.elapsed
        next.command = progress.command
        next.error = nil
        if watching { next.usage.live = progress.live }
        return next
    }
}
