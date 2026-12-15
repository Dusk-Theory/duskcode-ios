// One store for the engine over two: saved chats in SQLite, temporary chats in memory.
import Foundation

/// The engine's `ChatStore`: chats with negative ids are temporary and live in an
/// `EphemeralStore`, everything else goes to the saved store. Settings and projects are
/// always the saved store's.
///
/// The active chat is a temporary one while `temporaryActive` is set; it is never written to
/// the database, so a relaunch opens the last saved chat. Selecting or creating a saved
/// chat clears it.
final class ChatRouter: ChatStore, @unchecked Sendable {
    let saved: any ChatStore
    private let temporary = EphemeralStore()
    private let lock = NSLock()
    private var temporaryActive: Int64?

    init(saved: any ChatStore) {
        self.saved = saved
    }

    private func memory<T>(_ body: (EphemeralStore) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(temporary)
    }

    /// Start a temporary chat in `project` (`dusk.stale` when it does not exist) and make it active.
    @discardableResult
    func startTemporary(project: Int64?, created: Int64?) throws -> Int64 {
        if let project, try !saved.projects().contains(where: { $0.id == project }) { throw DuskError.stale }
        return memory {
            let id = $0.newChat(project: project, created: created)
            temporaryActive = id
            return id
        }
    }

    private func leaveTemporary() { memory { _ in temporaryActive = nil } }

    // MARK: Preferences

    func settings() throws -> Settings { try saved.settings() }
    func configure(_ settings: Settings) throws { try saved.configure(settings) }
    func takeTampering() -> Tampering { saved.takeTampering() }

    func active() throws -> Int64 {
        if let id = memory({ _ in temporaryActive }) { return id }
        return try saved.active()
    }

    // MARK: Chats

    /// Temporary chats first, newest first; then the saved ones in their order.
    func list() throws -> [Chat] { memory { $0.list() } + (try saved.list()) }

    func select(_ id: Int64) throws {
        guard id < 0 else {
            try saved.select(id)
            return leaveTemporary()
        }
        try memory {
            guard $0.contains(id) else { throw DuskError.missingChat }
            temporaryActive = id
        }
    }

    @discardableResult
    func newChat(project: Int64?, created: Int64?) throws -> Int64 {
        let id = try saved.newChat(project: project, created: created)
        leaveTemporary()
        return id
    }

    func rename(_ id: Int64, title: String) throws {
        if id < 0 { try memory { try $0.rename(id, title: title) } } else { try saved.rename(id, title: title) }
    }

    func pinChat(_ id: Int64, pinned: Bool) throws {
        if id < 0 { try memory { try $0.pinChat(id, pinned: pinned) } } else { try saved.pinChat(id, pinned: pinned) }
    }

    func folder(chat: Int64) throws -> SessionFolder {
        chat < 0 ? try memory { try $0.folder(chat: chat) } : try saved.folder(chat: chat)
    }

    func setFolder(chat: Int64, folder: String) throws {
        if chat < 0 { try memory { try $0.setFolder(chat: chat, folder: folder) } } else { try saved.setFolder(chat: chat, folder: folder) }
    }

    /// Deleting the active temporary chat returns to the saved active chat.
    func delete(_ id: Int64) throws {
        guard id < 0 else { return try saved.delete(id) }
        memory {
            _ = $0.delete(id)
            if temporaryActive == id { temporaryActive = nil }
        }
    }

    // MARK: Messages

    func history(_ chat: Int64) throws -> [Message] {
        chat < 0 ? try memory { try $0.history(chat) } : try saved.history(chat)
    }

    func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?, created: Int64?) throws {
        guard chat < 0 else {
            return try saved.append(chat: chat, role: role, content: content, detail: detail, elapsed: elapsed, created: created)
        }
        try memory { try $0.append(chat: chat, role: role, content: content, detail: detail, elapsed: elapsed, created: created) }
    }

    func lastMessage(_ chat: Int64) throws -> Int64 {
        chat < 0 ? try memory { try $0.lastMessage(chat) } : try saved.lastMessage(chat)
    }

    func pin(chat: Int64, message: Int64, pinned: Bool) throws {
        guard chat < 0 else { return try saved.pin(chat: chat, message: message, pinned: pinned) }
        try memory { try $0.pin(chat: chat, message: message, pinned: pinned) }
    }

    /// A fork of a temporary chat stays temporary.
    @discardableResult
    func fork(chat: Int64, through: Int64, title: String, created: Int64?) throws -> Int64 {
        guard chat < 0 else {
            let id = try saved.fork(chat: chat, through: through, title: title, created: created)
            leaveTemporary()
            return id
        }
        return try memory {
            let id = try $0.fork(chat: chat, through: through, title: title, created: created)
            temporaryActive = id
            return id
        }
    }

    func record(message: Int64, activity: ActivityStep) throws {
        guard message < 0 else { return try saved.record(message: message, activity: activity) }
        try memory { try $0.record(message: message, activity: activity) }
    }

    func addAttachments(message: Int64, _ attachments: [Attachment]) throws {
        guard message < 0 else { return try saved.addAttachments(message: message, attachments) }
        try memory { try $0.addAttachments(message: message, attachments) }
    }

    // MARK: Projects and policy

    func projects() throws -> [Project] { try saved.projects() }

    func projectID(chat: Int64) throws -> Int64? {
        chat < 0 ? try memory { try $0.projectID(chat: chat) } : try saved.projectID(chat: chat)
    }

    func attach(chat: Int64, project: Int64?) throws {
        guard chat < 0 else { return try saved.attach(chat: chat, project: project) }
        if let project, try !saved.projects().contains(where: { $0.id == project }) { throw DuskError.stale }
        try memory { try $0.attach(chat: chat, project: project) }
    }

    /// For a temporary chat a new project is saved, then attached in memory.
    func saveProject(chat: Int64, project: Project) throws {
        guard chat < 0 else { return try saved.saveProject(chat: chat, project: project) }
        guard memory({ $0.contains(chat) }) else { throw DuskError.stale }
        try saved.saveProject(chat: chat, project: project)
        guard project.id == 0 else { return }
        let created = try saved.projects().first { $0.path == project.path && $0.termux == project.termux }
        try attach(chat: chat, project: created?.id)
    }

    @discardableResult
    func createProject(_ project: Project, created: Int64?) throws -> Int64 {
        let id = try saved.createProject(project, created: created)
        leaveTemporary()
        return id
    }

    func forgetProject(_ id: Int64) throws {
        try saved.forgetProject(id)
        memory { $0.detach(project: id) }
    }

    func policy(chat: Int64) throws -> Policy {
        chat < 0 ? try memory { try $0.policy(chat: chat) } : try saved.policy(chat: chat)
    }

    func setPolicy(chat: Int64, policy: Policy) throws {
        guard chat < 0 else { return try saved.setPolicy(chat: chat, policy: policy) }
        try memory { try $0.setPolicy(chat: chat, policy: policy) }
    }

    // MARK: Search

    /// Saved chats only: a temporary chat leaves no trace, in search either.
    func search(_ query: String, limit: Int) throws -> [SearchHit] {
        try saved.search(query, limit: limit)
    }

    // MARK: Task board

    func tasks(chat: Int64) throws -> [AgentTask] {
        chat < 0 ? try memory { try $0.tasks(chat: chat) } : try saved.tasks(chat: chat)
    }

    func setTasks(chat: Int64, tasks: [AgentTask]) throws {
        guard chat < 0 else { return try saved.setTasks(chat: chat, tasks: tasks) }
        try memory { try $0.setTasks(chat: chat, tasks: tasks) }
    }

    // MARK: Scheduled tasks

    /// Saved projects and chats only; a temporary chat is never a schedule's target.
    func schedules() throws -> [Schedule] { try saved.schedules() }
    func saveSchedule(_ schedule: Schedule, created: Int64?) throws { try saved.saveSchedule(schedule, created: created) }
    func deleteSchedule(_ id: String) throws { try saved.deleteSchedule(id) }
}
