// The chats' subagents (the original's agent threads and their mailboxes,
// runtime/agent/messages): who asked whom, how each stands, what each said so far, and the
// messages waiting for a reader. The engine runs the agents (`Engine+Agents.swift`); the book
// keeps the limits and the record, and tells the engine of every change. Records, histories
// and messages are kept in a file, so the side panel still lists a chat's agents after a
// relaunch; an agent at work when the app stopped is marked interrupted and its asker told.
import Foundation
import os

public final class AgentBook: Sendable {
    /// Agents one thread may open; asking an earlier one again is not limited.
    public static let maxPerAsker = 16
    /// Agents in one chat's whole tree: the per-thread cap alone allows thousands three
    /// levels down.
    public static let maxPerChat = 32
    /// Agents below agents below the chat at most (the original's MAX_AGENT_DEPTH).
    public static let maxDepth = 3
    /// Messages from agents a chat takes between two of the user's.
    public static let maxMessagesPerTurn = 30

    struct State: Sendable {
        var records: [AgentRecord] = []
        /// Each agent's conversation: its tasks and messages, and its answers.
        var histories: [String: [Message]] = [:]
        var mail: [AgentMail] = []
        var onChange: (@Sendable () -> Void)?
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    private let saving = NSLock()
    private let file: URL?
    let now: @Sendable () -> Date

    /// `file` nil keeps everything in memory (tests, previews).
    public init(file: URL? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.file = file
        self.now = now
        guard let saved = file.flatMap(Self.load) else { return }
        let stamp = stamp
        state.withLock { state in
            state.records = saved.records
            state.histories = saved.histories
            state.mail = saved.mail.filter { if case .chat = $0.to { true } else { false } }
            for index in state.records.indices where state.records[index].status.busy {
                state.records[index].status = .interrupted
                state.records[index].finished = stamp
                let record = state.records[index]
                // Only the chat hears it: the agents above were cut off as well.
                guard record.parent == nil else { continue }
                let content = AgentLetter.compose(header: AgentLetter.header(name: record.name, id: record.id),
                                                  AgentLetter.interrupted)
                state.mail.append(AgentMail(to: .chat(record.chat), chat: record.chat, from: record.id, content: content,
                                            wakes: false))
            }
        }
        save()
    }

    /// Called whenever an agent starts, changes or ends, or a message arrives, off any actor.
    public func observe(_ change: @escaping @Sendable () -> Void) {
        state.withLock { $0.onChange = change }
    }

    var stamp: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }

    // MARK: Opening

    /// Whether `asker` (nil for the chat) of `chat` may open one more agent with `limit` at
    /// work; the words for the model when not.
    func refusal(chat: Int64, asker: String?, limit: Int) -> String? {
        state.withLock { state in
            let busy = state.records.filter(\.status.busy).count
            if busy >= limit {
                return "\(busy) agents are at work or waiting, the limit is \(limit); wait for one to finish (its answer "
                    + "arrives as a message), give the task to one of them with `thread`, or do it yourself"
            }
            let mine = state.records.filter { $0.chat == chat }
            if mine.count >= Self.maxPerChat {
                return "this chat has \(Self.maxPerChat) agents already; continue one of them with `thread` or do the "
                    + "work yourself"
            }
            if mine.filter({ $0.parent == asker }).count >= Self.maxPerAsker {
                return "this thread has opened \(Self.maxPerAsker) agent threads; continue one of them with `thread` instead"
            }
            return nil
        }
    }

    /// Record a new agent at work, with its first message.
    func open(_ record: AgentRecord, first: String) {
        state.withLock { state in
            state.records.append(record)
            state.histories[record.id] = [Message(role: "user", content: first)]
        }
        save()
        changed()
    }

    // MARK: Reading

    /// The chat's agents, oldest first.
    public func agents(chat: Int64) -> [AgentRecord] {
        state.withLock { $0.records.filter { $0.chat == chat } }
    }

    public func record(_ id: String) -> AgentRecord? {
        state.withLock { $0.records.first { $0.id == id } }
    }

    /// The agent `key` (its id or its name, any case) that `asker` of `chat` opened.
    func asked(by asker: String?, chat: Int64, key: String) -> AgentRecord? {
        state.withLock { state in
            let threads = state.records.filter { $0.chat == chat && $0.parent == asker }
            if let exact = threads.first(where: { $0.id == key }) { return exact }
            // Short generated names can collide. Never deliver to an arbitrary sibling.
            let matches = threads.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
            return matches.count == 1 ? matches.first : nil
        }
    }

    func history(_ id: String) -> [Message] {
        state.withLock { $0.histories[id] ?? [] }
    }

    /// Agents at work now, in every chat.
    var working: Int {
        state.withLock { $0.records.filter(\.working).count }
    }

    /// Some agent of `chat` is at work or waits for a slot.
    func busy(chat: Int64) -> Bool {
        state.withLock { $0.records.contains { $0.chat == chat && $0.status.busy } }
    }

    /// The agent and every agent below it.
    func family(_ id: String) -> [AgentRecord] {
        state.withLock { state in
            var found: [AgentRecord] = []
            var visited = Set<String>()
            var level: Set<String> = [id]
            while !level.isEmpty {
                let now = state.records.filter { level.contains($0.id) }
                visited.formUnion(level)
                found += now
                level = Set(state.records.filter { $0.parent.map(level.contains) ?? false }.map(\.id)).subtracting(visited)
            }
            return found
        }
    }

    // MARK: Changing

    /// Change agent `id`; `save` for what a relaunch must know (status, answer, history).
    func update(_ id: String, save shouldSave: Bool = false, _ change: (inout AgentRecord) -> Void) {
        // The change runs under the lock and does not outlive the call.
        let found = state.withLockUnchecked { state -> Bool in
            guard let index = state.records.firstIndex(where: { $0.id == id }) else { return false }
            change(&state.records[index])
            return true
        }
        guard found else { return }
        if shouldSave { save() }
        changed()
    }

    func remember(_ id: String, _ messages: [Message]) {
        state.withLock { $0.histories[id, default: []] += messages }
    }

    /// Stop recording the chat's agents and their messages: the chat is gone.
    public func forget(chat: Int64) {
        state.withLock { state in
            let gone = Set(state.records.filter { $0.chat == chat }.map(\.id))
            state.records.removeAll { $0.chat == chat }
            for id in gone { state.histories[id] = nil }
            state.mail.removeAll { $0.chat == chat }
        }
        save()
        changed()
    }

    // MARK: Messages

    func post(_ mail: AgentMail) {
        state.withLock { $0.mail.append(mail) }
        save()
        changed()
    }

    /// Take what waits for `recipient`, oldest first, at most `limit`.
    func take(_ recipient: AgentRecipient, limit: Int = .max) -> [AgentMail] {
        let taken = state.withLock { state -> [AgentMail] in
            let taken = Array(state.mail.filter { $0.to == recipient }.prefix(limit))
            guard !taken.isEmpty else { return [] }
            var left = taken.count
            state.mail.removeAll { mail in
                guard left > 0, mail.to == recipient else { return false }
                left -= 1
                return true
            }
            return taken
        }
        if !taken.isEmpty { save() }
        return taken
    }

    func hasMail(_ recipient: AgentRecipient, waking: Bool = false) -> Bool {
        state.withLock { $0.mail.contains { $0.to == recipient && (!waking || $0.wakes) } }
    }

    /// Chats with a message that should start a turn, in the order they came.
    var wakingChats: [Int64] {
        state.withLock { state in
            var seen = Set<Int64>()
            return state.mail.compactMap { mail -> Int64? in
                guard mail.wakes, case let .chat(chat) = mail.to else { return nil }
                return seen.insert(chat).inserted ? chat : nil
            }
        }
    }

    /// Drop what waits for agent `id`: it was stopped.
    func drop(_ id: String) {
        state.withLock { $0.mail.removeAll { $0.to == .agent(id) } }
    }

    func changed() {
        state.withLock { $0.onChange }?()
    }

    // MARK: File

    struct Saved: Codable {
        var records: [AgentRecord]
        var histories: [String: [Message]]
        var mail: [AgentMail]
    }

    static func load(_ file: URL) -> Saved? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// Write the saved chats' agents; a temporary chat's live in memory only. A failed
    /// write only loses what the next start would show.
    func save() {
        guard let file else { return }
        saving.withLock {
            let saved = state.withLock { state in
                let kept = state.records.filter { $0.chat > 0 }
                let ids = Set(kept.map(\.id))
                return Saved(records: kept, histories: state.histories.filter { ids.contains($0.key) },
                             mail: state.mail.filter { $0.chat > 0 })
            }
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
