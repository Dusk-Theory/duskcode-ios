import Foundation

/// Persistence. One SQLite file with tables `chats`, `messages`, `preferences`, `projects`,
/// `actions`, `tasks`, `attachments`, `schedules`; schema versions 1...6 are applied in order
/// through `PRAGMA user_version` (1...4 are Android's format, 5 and 6 are iOS-only, see `Schema`). A new
/// file gets default settings and one empty chat, which is active. There is always at
/// least one chat and an active chat.
///
/// Times (`created`) are Unix milliseconds chosen by the engine; nil leaves them unknown.
///
/// Errors are `DuskError` with the codes named below; SQLite failures may be thrown as any
/// error. The engine calls a store from its own actor only, one call at a time; the
/// `Sendable` requirement exists so the store can be handed to the actor (an implementation
/// may be a `final class … @unchecked Sendable` around one connection).
public protocol ChatStore: AnyObject, Sendable {
    // MARK: Preferences

    /// The stored settings; missing JSON keys take their defaults. Settings changed outside
    /// the store are reset to `Settings.default` and reported by `takeTampering()`.
    func settings() throws -> Settings
    /// Store settings as they are. Validation is the engine's job.
    func configure(_ settings: Settings) throws
    /// The active chat.
    func active() throws -> Int64
    /// What failed its integrity check since the last call, already replaced by its safe
    /// state (see `Tampering`); clears the report. Empty for a store nothing else can write.
    func takeTampering() -> Tampering

    // MARK: Chats

    /// All chats: pinned first, then by `updated`, else by their newest message (chats with
    /// neither first), then id, all descending.
    func list() throws -> [Chat]
    /// Make `id` the active chat. `dusk.missing_chat` when it does not exist.
    func select(_ id: Int64) throws
    /// Create an empty chat in `project` (`dusk.stale` when that project does not exist),
    /// make it active, return its id.
    @discardableResult func newChat(project: Int64?, created: Int64?) throws -> Int64
    /// Set a trimmed title. `dusk.empty_title` when it is blank.
    func rename(_ id: Int64, title: String) throws
    /// Pin a chat to the top of `list()` or unpin it. `dusk.missing_chat` when it does not exist.
    func pinChat(_ id: Int64, pinned: Bool) throws
    /// The chat's session folder. A stored value that is not a `chats/<name>` folder reads
    /// as `.none`, so a forged one is never used as a path.
    func folder(chat: Int64) throws -> SessionFolder
    /// Record the folder made for the chat.
    func setFolder(chat: Int64, folder: String) throws
    /// Delete the chat with its messages and actions. When it was the last chat a new empty
    /// one is created; when it was active the newest remaining chat becomes active.
    func delete(_ id: Int64) throws

    // MARK: Messages

    /// The transcript of a chat in order, each message with its recorded actions.
    func history(_ chat: Int64) throws -> [Message]
    /// Add a message. The first user message of an untitled chat also sets the chat title
    /// to the first 48 characters of its first line (see `Database::append`). `created` also
    /// becomes the chat's `updated`.
    func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?, created: Int64?) throws
    /// Id of the newest message of the chat.
    func lastMessage(_ chat: Int64) throws -> Int64
    /// Pin or unpin. `dusk.stale` when the message is not in that chat.
    func pin(chat: Int64, message: Int64, pinned: Bool) throws
    /// Copy the chat up to and including message `through` (messages, their actions, project
    /// and policy) into a new chat with `title`, make it active, return its id.
    /// `dusk.stale` when the message is not in that chat.
    @discardableResult func fork(chat: Int64, through: Int64, title: String, created: Int64?) throws -> Int64
    /// Store one tool step with the user message that started the turn.
    func record(message: Int64, activity: ActivityStep) throws
    /// Store the files sent with a message, in order; `history` returns them in
    /// `Message.attachments`. Rows whose payload is not a valid `Attachment` are skipped on
    /// read. Forks copy them.
    func addAttachments(message: Int64, _ attachments: [Attachment]) throws

    // MARK: Projects and policy

    /// All projects ordered by name, case-insensitively. A project changed outside the
    /// store is removed and reported by `takeTampering()`.
    func projects() throws -> [Project]
    /// The project a chat is attached to.
    func projectID(chat: Int64) throws -> Int64?
    /// Attach or detach (nil). `dusk.stale` when the chat or project does not exist.
    func attach(chat: Int64, project: Int64?) throws
    /// `project.id == 0`: create and attach to `chat` (`dusk.duplicate_project` when the same
    /// shell and path exist). Otherwise update name and note of the project with that id,
    /// path and shell (`dusk.stale` when none). `dusk.invalid_project` for a blank or
    /// overlong name, a note over `Limits.noteCharacters` or a path with empty, "." or ".." components or
    /// control characters; limits as in `save_project`.
    func saveProject(chat: Int64, project: Project) throws
    /// Create a project (checks as `saveProject`) and an empty chat in it, make that chat
    /// active and return its id, all in one transaction.
    @discardableResult func createProject(_ project: Project, created: Int64?) throws -> Int64
    /// Delete a project. Its chats stay and lose the attachment.
    func forgetProject(_ id: Int64) throws
    /// The chat's context policy, `Policy.default` when none was stored. A policy changed
    /// outside the store is removed and reported by `takeTampering()`.
    func policy(chat: Int64) throws -> Policy
    /// `dusk.invalid_limits` unless turns is -1...10000, threshold is 0 or 50...95 and the
    /// note is at most `Limits.noteCharacters` characters.
    func setPolicy(chat: Int64, policy: Policy) throws

    // MARK: Search

    /// Messages of the user and the model that hold `query` (`TextFold`), newest first, at
    /// most `limit`. A store without search finds nothing.
    func search(_ query: String, limit: Int) throws -> [SearchHit]

    // MARK: Task board

    /// The chat's task board in order; empty when it has none. Rows that do not decode are
    /// skipped. Forks copy the board; deleting the chat deletes it.
    func tasks(chat: Int64) throws -> [AgentTask]
    /// Replace the chat's board. `dusk.missing_chat` when the chat does not exist.
    func setTasks(chat: Int64, tasks: [AgentTask]) throws

    // MARK: Scheduled tasks

    /// Every scheduled task, soonest first, the ones that will not run again last. A task
    /// changed outside the store is removed and reported by `takeTampering()`. A store
    /// without schedules has none.
    func schedules() throws -> [Schedule]
    /// Write a task as it is, new or changed; checking it is the engine's job. `dusk.stale`
    /// when its project does not exist; a `chat` that does not exist is stored as nil.
    func saveSchedule(_ schedule: Schedule, created: Int64?) throws
    func deleteSchedule(_ id: String) throws
}

extension ChatStore {
    public func search(_ query: String, limit: Int) throws -> [SearchHit] { [] }

    public func schedules() throws -> [Schedule] { [] }
    public func saveSchedule(_ schedule: Schedule, created: Int64?) throws { throw DuskError.unavailable }
    public func deleteSchedule(_ id: String) throws {}

    /// A new chat in the active chat's project (`Request.new`).
    @discardableResult func newChat() throws -> Int64 {
        try newChat(project: projectID(chat: active()), created: nil)
    }

    func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?) throws {
        try append(chat: chat, role: role, content: content, detail: detail, elapsed: elapsed, created: nil)
    }

    @discardableResult func fork(chat: Int64, through: Int64, title: String) throws -> Int64 {
        try fork(chat: chat, through: through, title: title, created: nil)
    }
}
