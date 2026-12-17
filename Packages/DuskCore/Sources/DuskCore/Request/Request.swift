// Port of the `Request` sealed interface (Contract.kt) / enum (native/src/bridge.rs).
// JSON form: an object with the discriminator "op" and the case's fields beside it,
// e.g. {"op":"send","text":"hi"} — the same wire shape as Android.
import Foundation

/// Result of a terminal command for the pending `Command` with the same `id`.
public struct ToolResult: Codable, Sendable, Equatable {
    public var id: Int64
    /// What the model reads.
    public var output: String
    public var report: Report?
    /// Android transport flag (reply with a `Receipt` instead of a `Snapshot`). On iOS use
    /// `Engine.submit(_:)` for the receipt; `Engine.execute(.toolResult)` returns a snapshot.
    public var incremental: Bool

    public init(id: Int64, output: String, report: Report? = nil, incremental: Bool = false) {
        self.id = id
        self.output = output
        self.report = report
        self.incremental = incremental
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        output = try c.decode(String.self, forKey: .output)
        report = try c.decodeIfPresent(Report.self, forKey: .report)
        incremental = try c.decodeIfPresent(Bool.self, forKey: .incremental) ?? false
    }
}

/// Everything the UI can ask of the engine. Cases marked "direct" have a typed `Engine` method and
/// are rejected by `Engine.execute`.
public enum Request: Sendable, Equatable {
    /// Create or update a project and attach it to `chat`. `project.id == 0` creates.
    case saveProject(chat: Int64, project: Project)
    /// Attach `chat` to a project, or detach with nil.
    case attach(chat: Int64, project: Int64?)
    case forgetProject(id: Int64)
    /// Set the context policy of `chat` (must be the active chat).
    case context(chat: Int64, policy: Policy)
    /// Direct: `Engine.summarize`.
    case summarize(chat: Int64, endpoint: String, model: String)
    /// Direct: `Engine.estimate`.
    case estimate(chat: Int64, text: String)
    /// Direct: `Engine.diff`.
    case diff(before: [String: String], after: [String: String], partial: Bool)
    /// Open the database at `path`. Must be the first request. `plugins` is unused on iOS.
    case open(path: String, plugins: String)
    /// Android progress tick. On iOS progress arrives through `Engine.updates()`; the engine
    /// treats this as `refresh`.
    case poll
    /// Re-read the state without changing anything (Rust-only case).
    case refresh
    /// Direct: `Engine.markdown`.
    case markdown(text: String)
    case pin(chat: Int64, id: Int64, pinned: Bool)
    /// Copy `chat` up to and including message `id` into a new chat and select it.
    case fork(chat: Int64, id: Int64, title: String)
    /// Direct: `Engine.count`.
    case count(text: String)
    /// Start a new chat unless the active one is still empty.
    case new
    case select(id: Int64)
    /// Rename the active chat.
    case rename(text: String)
    /// Delete the active chat, stopping its turn.
    case delete
    /// Save settings and connect (`remote`) or disconnect the provider. `key` nil keeps the
    /// key in memory when the endpoint is unchanged.
    case configure(settings: Settings, remote: Bool, key: String?)
    /// Send a user message in the active chat and start a turn.
    case send(text: String)
    /// Report the window a model catalog states; ignored once the server told its own.
    case catalogLimit(endpoint: String, model: String, limit: Int)
    case zoom(percent: Int)
    /// Wear a theme of `ThemeCatalog` in a mode of `ThemeCatalog.modes`; unknown values
    /// fall back to the default theme and `system`.
    case theme(id: String, mode: String)
    /// Direct: `Engine.models`.
    case models(endpoint: String, key: String?)
    case toolResult(ToolResult)
    /// The user allowed the pending native tool call `id` (`Command.tool` set): the engine
    /// runs it and records its step. `dusk.stale` for any other id.
    case approveTool(id: Int64)
    /// Stop the running turn, keeping the partial answer.
    case stop
    /// Start a chat in `project` (nil: none) and select it; a temporary one lives in memory
    /// only. An empty active chat of the same kind and project is kept instead.
    case start(project: Int64?, temporary: Bool)
    /// Create a project and a new chat in it, and select that chat (one transaction).
    case createProject(project: Project)
    /// Rename any chat.
    case renameChat(id: Int64, text: String)
    /// Delete any chat, stopping its turn.
    case deleteChat(id: Int64)
    /// Pin a chat to the top of the history, or unpin it.
    case pinChat(id: Int64, pinned: Bool)
    /// Add or update a provider profile (an empty id adds one), make it active and connect.
    /// Saving records consent to send chats to its host. `key` nil keeps the key in memory
    /// for its endpoint; keyless profiles need none.
    case saveProvider(profile: ProviderProfile, key: String?)
    /// Make a saved profile active and connect. `dusk.key_required` without its key.
    case selectProvider(id: String)
    /// Remove a profile and forget its key; forgetting the active one disconnects.
    case forgetProvider(id: String)
    /// Hand the engine the key of a saved profile's endpoint (memory only), e.g. at launch;
    /// an empty key forgets it.
    case unlock(endpoint: String, key: String)
    /// `send` with files the engine stored for the active chat (`Engine.addSource`); the
    /// text may be empty when there are files.
    case sendAttached(text: String, attachments: [Attachment])
    /// `sendAttached` that does not wait: the running turn, of any chat, is stopped as
    /// `stop` stops it (the partial answer kept) and the message is answered at once.
    case sendNow(text: String, attachments: [Attachment])
    /// Ask again for the active chat's last user message, which has no answer: after a
    /// failed turn, and with `images` false without its pictures (`dusk.unsupported_pictures`).
    case resend(images: Bool)
    /// Make (`draft.id` nil) or change a scheduled task; the engine works out its next run.
    /// `dusk.invalid_schedule`, `dusk.schedule_past`, `dusk.schedule_interval`,
    /// `dusk.too_many_schedules`, `dusk.project_required` (D23).
    case saveSchedule(draft: ScheduleDraft)
    case deleteSchedule(id: String)
    /// Run a scheduled task now, unattended, and select its chat. A due task's next run
    /// moves on; one run makes up for every missed one. `dusk.busy` while a turn runs.
    case runSchedule(id: String)
    /// Catch up: start the earliest due task, unattended, without changing the selected
    /// chat, and list it in `Snapshot.away`. Nothing happens while a turn runs; the others
    /// stay due for the next call. Never throws for a task that cannot start: that is
    /// reported in `Snapshot.away`.
    case runDue
    /// Shortcuts: send `text` unattended in a new chat of `project` and select it. The text
    /// is untrusted: checked as a schedule's prompt.
    case ask(project: Int64, text: String)
    /// Forget `Snapshot.away`.
    case dismissAway
    /// Stop background job `id` of the active chat (`Snapshot.jobs`); its agent is told it
    /// was cancelled. `dusk.stale` for a job the chat does not have.
    case cancelJob(id: String)
    /// Stop subagent `id` (`Snapshot.agents`) and every agent below it; whoever asked it is
    /// told. `dusk.stale` for an agent the app does not know.
    case stopAgent(id: String)
}

extension Request {
    /// The "op" value of this case.
    public var op: String {
        switch self {
        case .saveProject: "saveProject"
        case .attach: "attach"
        case .forgetProject: "forgetProject"
        case .context: "context"
        case .summarize: "summarize"
        case .estimate: "estimate"
        case .diff: "diff"
        case .open: "open"
        case .poll: "poll"
        case .refresh: "refresh"
        case .markdown: "markdown"
        case .pin: "pin"
        case .fork: "fork"
        case .count: "count"
        case .new: "new"
        case .select: "select"
        case .rename: "rename"
        case .delete: "delete"
        case .configure: "configure"
        case .send: "send"
        case .catalogLimit: "catalogLimit"
        case .zoom: "zoom"
        case .theme: "theme"
        case .models: "models"
        case .toolResult: "toolResult"
        case .approveTool: "approveTool"
        case .stop: "stop"
        case .start: "start"
        case .createProject: "createProject"
        case .renameChat: "renameChat"
        case .deleteChat: "deleteChat"
        case .pinChat: "pinChat"
        case .saveProvider: "saveProvider"
        case .selectProvider: "selectProvider"
        case .forgetProvider: "forgetProvider"
        case .unlock: "unlock"
        case .sendAttached: "sendAttached"
        case .sendNow: "sendNow"
        case .resend: "resend"
        case .saveSchedule: "saveSchedule"
        case .deleteSchedule: "deleteSchedule"
        case .runSchedule: "runSchedule"
        case .runDue: "runDue"
        case .ask: "ask"
        case .dismissAway: "dismissAway"
        case .cancelJob: "cancelJob"
        case .stopAgent: "stopAgent"
        }
    }
}

extension Request: Codable {
    private enum Key: String, CodingKey {
        case op, chat, project, id, policy, endpoint, model, text, before, after, partial, path, plugins
        case pinned, title, settings, remote, key, limit, percent, temporary, profile, mode
        case attachments, images, draft
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let op = try c.decode(String.self, forKey: .op)
        switch op {
        case "saveProject":
            self = .saveProject(chat: try c.decode(Int64.self, forKey: .chat), project: try c.decode(Project.self, forKey: .project))
        case "attach":
            self = .attach(chat: try c.decode(Int64.self, forKey: .chat), project: try c.decodeIfPresent(Int64.self, forKey: .project))
        case "forgetProject":
            self = .forgetProject(id: try c.decode(Int64.self, forKey: .id))
        case "context":
            self = .context(chat: try c.decode(Int64.self, forKey: .chat), policy: try c.decode(Policy.self, forKey: .policy))
        case "summarize":
            self = .summarize(chat: try c.decode(Int64.self, forKey: .chat), endpoint: try c.decode(String.self, forKey: .endpoint),
                              model: try c.decode(String.self, forKey: .model))
        case "estimate":
            self = .estimate(chat: try c.decode(Int64.self, forKey: .chat), text: try c.decode(String.self, forKey: .text))
        case "diff":
            self = .diff(before: try c.decode([String: String].self, forKey: .before),
                         after: try c.decode([String: String].self, forKey: .after),
                         partial: try c.decode(Bool.self, forKey: .partial))
        case "open":
            self = .open(path: try c.decode(String.self, forKey: .path), plugins: try c.decode(String.self, forKey: .plugins))
        case "poll": self = .poll
        case "refresh": self = .refresh
        case "markdown": self = .markdown(text: try c.decode(String.self, forKey: .text))
        case "pin":
            self = .pin(chat: try c.decode(Int64.self, forKey: .chat), id: try c.decode(Int64.self, forKey: .id),
                        pinned: try c.decode(Bool.self, forKey: .pinned))
        case "fork":
            self = .fork(chat: try c.decode(Int64.self, forKey: .chat), id: try c.decode(Int64.self, forKey: .id),
                         title: try c.decode(String.self, forKey: .title))
        case "count": self = .count(text: try c.decode(String.self, forKey: .text))
        case "new": self = .new
        case "select": self = .select(id: try c.decode(Int64.self, forKey: .id))
        case "rename": self = .rename(text: try c.decode(String.self, forKey: .text))
        case "delete": self = .delete
        case "configure":
            self = .configure(settings: try c.decode(Settings.self, forKey: .settings), remote: try c.decode(Bool.self, forKey: .remote),
                              key: try c.decodeIfPresent(String.self, forKey: .key))
        case "send": self = .send(text: try c.decode(String.self, forKey: .text))
        case "catalogLimit":
            self = .catalogLimit(endpoint: try c.decode(String.self, forKey: .endpoint), model: try c.decode(String.self, forKey: .model),
                                 limit: try c.decode(Int.self, forKey: .limit))
        case "zoom": self = .zoom(percent: try c.decode(Int.self, forKey: .percent))
        case "theme": self = .theme(id: try c.decode(String.self, forKey: .id), mode: try c.decode(String.self, forKey: .mode))
        case "models":
            self = .models(endpoint: try c.decode(String.self, forKey: .endpoint), key: try c.decodeIfPresent(String.self, forKey: .key))
        case "toolResult": self = .toolResult(try ToolResult(from: decoder))
        case "approveTool": self = .approveTool(id: try c.decode(Int64.self, forKey: .id))
        case "stop": self = .stop
        case "start":
            self = .start(project: try c.decodeIfPresent(Int64.self, forKey: .project),
                          temporary: try c.decodeIfPresent(Bool.self, forKey: .temporary) ?? false)
        case "createProject": self = .createProject(project: try c.decode(Project.self, forKey: .project))
        case "renameChat":
            self = .renameChat(id: try c.decode(Int64.self, forKey: .id), text: try c.decode(String.self, forKey: .text))
        case "deleteChat": self = .deleteChat(id: try c.decode(Int64.self, forKey: .id))
        case "pinChat":
            self = .pinChat(id: try c.decode(Int64.self, forKey: .id), pinned: try c.decode(Bool.self, forKey: .pinned))
        case "saveProvider":
            self = .saveProvider(profile: try c.decode(ProviderProfile.self, forKey: .profile),
                                 key: try c.decodeIfPresent(String.self, forKey: .key))
        case "selectProvider": self = .selectProvider(id: try c.decode(String.self, forKey: .id))
        case "forgetProvider": self = .forgetProvider(id: try c.decode(String.self, forKey: .id))
        case "unlock":
            self = .unlock(endpoint: try c.decode(String.self, forKey: .endpoint), key: try c.decode(String.self, forKey: .key))
        case "sendAttached":
            self = .sendAttached(text: try c.decode(String.self, forKey: .text),
                                 attachments: try c.decode([Attachment].self, forKey: .attachments))
        case "sendNow":
            self = .sendNow(text: try c.decode(String.self, forKey: .text),
                            attachments: try c.decode([Attachment].self, forKey: .attachments))
        case "resend": self = .resend(images: try c.decode(Bool.self, forKey: .images))
        case "saveSchedule": self = .saveSchedule(draft: try c.decode(ScheduleDraft.self, forKey: .draft))
        case "deleteSchedule": self = .deleteSchedule(id: try c.decode(String.self, forKey: .id))
        case "runSchedule": self = .runSchedule(id: try c.decode(String.self, forKey: .id))
        case "runDue": self = .runDue
        case "ask":
            self = .ask(project: try c.decode(Int64.self, forKey: .project), text: try c.decode(String.self, forKey: .text))
        case "dismissAway": self = .dismissAway
        case "cancelJob": self = .cancelJob(id: try c.decode(String.self, forKey: .id))
        case "stopAgent": self = .stopAgent(id: try c.decode(String.self, forKey: .id))
        default:
            throw DecodingError.dataCorruptedError(forKey: .op, in: c, debugDescription: "unknown op \(op)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(op, forKey: .op)
        switch self {
        case let .saveProject(chat, project):
            try c.encode(chat, forKey: .chat)
            try c.encode(project, forKey: .project)
        case let .attach(chat, project):
            try c.encode(chat, forKey: .chat)
            try c.encodeIfPresent(project, forKey: .project)
        case let .forgetProject(id):
            try c.encode(id, forKey: .id)
        case let .context(chat, policy):
            try c.encode(chat, forKey: .chat)
            try c.encode(policy, forKey: .policy)
        case let .summarize(chat, endpoint, model):
            try c.encode(chat, forKey: .chat)
            try c.encode(endpoint, forKey: .endpoint)
            try c.encode(model, forKey: .model)
        case let .estimate(chat, text):
            try c.encode(chat, forKey: .chat)
            try c.encode(text, forKey: .text)
        case let .diff(before, after, partial):
            try c.encode(before, forKey: .before)
            try c.encode(after, forKey: .after)
            try c.encode(partial, forKey: .partial)
        case let .open(path, plugins):
            try c.encode(path, forKey: .path)
            try c.encode(plugins, forKey: .plugins)
        case .poll, .refresh, .new, .delete, .stop, .runDue, .dismissAway:
            break
        case let .markdown(text), let .count(text), let .rename(text), let .send(text):
            try c.encode(text, forKey: .text)
        case let .pin(chat, id, pinned):
            try c.encode(chat, forKey: .chat)
            try c.encode(id, forKey: .id)
            try c.encode(pinned, forKey: .pinned)
        case let .fork(chat, id, title):
            try c.encode(chat, forKey: .chat)
            try c.encode(id, forKey: .id)
            try c.encode(title, forKey: .title)
        case let .select(id), let .approveTool(id):
            try c.encode(id, forKey: .id)
        case let .configure(settings, remote, key):
            try c.encode(settings, forKey: .settings)
            try c.encode(remote, forKey: .remote)
            try c.encodeIfPresent(key, forKey: .key)
        case let .catalogLimit(endpoint, model, limit):
            try c.encode(endpoint, forKey: .endpoint)
            try c.encode(model, forKey: .model)
            try c.encode(limit, forKey: .limit)
        case let .zoom(percent):
            try c.encode(percent, forKey: .percent)
        case let .theme(id, mode):
            try c.encode(id, forKey: .id)
            try c.encode(mode, forKey: .mode)
        case let .models(endpoint, key):
            try c.encode(endpoint, forKey: .endpoint)
            try c.encodeIfPresent(key, forKey: .key)
        case let .toolResult(result):
            try result.encode(to: encoder)
        case let .start(project, temporary):
            try c.encodeIfPresent(project, forKey: .project)
            try c.encode(temporary, forKey: .temporary)
        case let .createProject(project):
            try c.encode(project, forKey: .project)
        case let .renameChat(id, text):
            try c.encode(id, forKey: .id)
            try c.encode(text, forKey: .text)
        case let .deleteChat(id):
            try c.encode(id, forKey: .id)
        case let .pinChat(id, pinned):
            try c.encode(id, forKey: .id)
            try c.encode(pinned, forKey: .pinned)
        case let .saveProvider(profile, key):
            try c.encode(profile, forKey: .profile)
            try c.encodeIfPresent(key, forKey: .key)
        case let .selectProvider(id), let .forgetProvider(id), let .deleteSchedule(id), let .runSchedule(id):
            try c.encode(id, forKey: .id)
        case let .saveSchedule(draft):
            try c.encode(draft, forKey: .draft)
        case let .ask(project, text):
            try c.encode(project, forKey: .project)
            try c.encode(text, forKey: .text)
        case let .unlock(endpoint, key):
            try c.encode(endpoint, forKey: .endpoint)
            try c.encode(key, forKey: .key)
        case let .sendAttached(text, attachments), let .sendNow(text, attachments):
            try c.encode(text, forKey: .text)
            try c.encode(attachments, forKey: .attachments)
        case let .resend(images):
            try c.encode(images, forKey: .images)
        case let .cancelJob(id), let .stopAgent(id):
            try c.encode(id, forKey: .id)
        }
    }
}
