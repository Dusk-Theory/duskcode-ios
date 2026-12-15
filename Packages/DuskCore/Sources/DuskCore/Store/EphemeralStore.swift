// Temporary chats (decision D10): kept in memory only, so they are gone when the process
// ends, as the original's temporary chats are.
import Foundation

/// The chat part of a store, in memory. Chat and message ids count down from -1, so they
/// never meet SQLite's positive rowids and `ChatRouter` can tell them apart by sign.
///
/// Nothing here is written anywhere. Not thread-safe on its own: `ChatRouter` serializes it.
final class EphemeralStore {
    private struct Entry {
        var chat: Chat
        var messages: [Message] = []
        var policy = Policy.default
        var folder = SessionFolder.pending
        var tasks: [AgentTask] = []
    }

    /// Newest first.
    private var entries: [Entry] = []
    private var nextChat: Int64 = -1
    private var nextMessage: Int64 = -1

    private func index(_ chat: Int64) throws -> Int {
        guard let index = entries.firstIndex(where: { $0.chat.id == chat }) else { throw DuskError.missingChat }
        return index
    }

    private func messageIndex(chat: Int, message: Int64) throws -> Int {
        guard let index = entries[chat].messages.firstIndex(where: { $0.id == message }) else { throw DuskError.stale }
        return index
    }

    // MARK: Chats

    func list() -> [Chat] { entries.map(\.chat) }

    func contains(_ chat: Int64) -> Bool { entries.contains { $0.chat.id == chat } }

    func newChat(project: Int64?, created: Int64?) -> Int64 {
        let id = nextChat
        nextChat -= 1
        entries.insert(Entry(chat: Chat(id: id, title: "", project: project, updated: created)), at: 0)
        return id
    }

    func rename(_ id: Int64, title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw DuskError.emptyTitle }
        entries[try index(id)].chat.title = title
    }

    func pinChat(_ id: Int64, pinned: Bool) throws {
        entries[try index(id)].chat.pinned = pinned
    }

    /// Forget the chat and return its folder, for the caller to remove.
    func delete(_ id: Int64) -> SessionFolder {
        guard let index = try? index(id) else { return .none }
        return entries.remove(at: index).folder
    }

    // MARK: Messages

    func history(_ chat: Int64) throws -> [Message] { entries[try index(chat)].messages }

    func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?, created: Int64?) throws {
        let index = try index(chat)
        if role == "user", entries[index].chat.title.isEmpty { entries[index].chat.title = SQLiteStore.title(from: content) }
        entries[index].messages.append(Message(role: role, content: content, detail: detail, elapsed: elapsed,
                                               id: nextMessage, created: created))
        nextMessage -= 1
        if let created { entries[index].chat.updated = created }
    }

    func lastMessage(_ chat: Int64) throws -> Int64 {
        guard let id = entries[try index(chat)].messages.last?.id else { throw DuskError.stale }
        return id
    }

    func pin(chat: Int64, message: Int64, pinned: Bool) throws {
        let chat = try index(chat)
        entries[chat].messages[try messageIndex(chat: chat, message: message)].pinned = pinned
    }

    /// The copy stays temporary, with its project and policy and a folder of its own.
    func fork(chat: Int64, through: Int64, title: String, created: Int64?) throws -> Int64 {
        let source = entries[try index(chat)]
        let last = try messageIndex(chat: try index(chat), message: through)
        let id = newChat(project: source.chat.project, created: created)
        entries[0].chat.title = title
        entries[0].policy = source.policy
        entries[0].tasks = source.tasks
        entries[0].messages = source.messages[...last].map {
            var message = $0
            message.id = nextMessage
            nextMessage -= 1
            return message
        }
        return id
    }

    func record(message: Int64, activity: ActivityStep) throws {
        for chat in entries.indices {
            if let index = entries[chat].messages.firstIndex(where: { $0.id == message }) {
                entries[chat].messages[index].actions.append(activity)
                return
            }
        }
        throw DuskError.stale
    }

    func addAttachments(message: Int64, _ attachments: [Attachment]) throws {
        for chat in entries.indices {
            if let index = entries[chat].messages.firstIndex(where: { $0.id == message }) {
                entries[chat].messages[index].attachments += attachments
                return
            }
        }
        throw DuskError.stale
    }

    // MARK: Projects, policy, folder

    func projectID(chat: Int64) throws -> Int64? { entries[try index(chat)].chat.project }

    func attach(chat: Int64, project: Int64?) throws {
        guard let index = try? index(chat) else { throw DuskError.stale }
        entries[index].chat.project = project
    }

    /// A forgotten project's chats lose it, as `ON DELETE SET NULL` does for saved chats.
    func detach(project: Int64) {
        for index in entries.indices where entries[index].chat.project == project { entries[index].chat.project = nil }
    }

    func policy(chat: Int64) throws -> Policy { entries[try index(chat)].policy }

    func setPolicy(chat: Int64, policy: Policy) throws {
        guard policy.isValid else { throw DuskError.invalidLimits }
        entries[try index(chat)].policy = policy
    }

    func folder(chat: Int64) throws -> SessionFolder { entries[try index(chat)].folder }

    func setFolder(chat: Int64, folder: String) throws { entries[try index(chat)].folder = .ready(folder) }

    func tasks(chat: Int64) throws -> [AgentTask] { entries[try index(chat)].tasks }

    func setTasks(chat: Int64, tasks: [AgentTask]) throws { entries[try index(chat)].tasks = tasks }
}
