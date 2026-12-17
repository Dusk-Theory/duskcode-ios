// The fakes and the fixture of the engine tests: every dependency is a fake.
import Foundation
import Testing
@testable import DuskCore

/// An in-memory `ChatStore` with the documented behaviour and none of the validation.
final class MemoryStore: ChatStore, @unchecked Sendable {
    private let lock = NSLock()
    private var preferences = Settings()
    private var chats: [Chat] = [Chat(id: 1, title: "")]
    private var messages: [Int64: [Message]] = [:]
    private var policies: [Int64: Policy] = [:]
    private var catalog: [Project] = []
    private var current: Int64 = 1
    private var nextChat: Int64 = 2
    private var nextMessage: Int64 = 1
    private var nextProject: Int64 = 1

    func settings() throws -> Settings { lock.withLock { preferences } }
    func configure(_ settings: Settings) throws { lock.withLock { preferences = settings } }
    func active() throws -> Int64 { lock.withLock { current } }
    func takeTampering() -> Tampering { [] }

    private func ordered() -> [Chat] {
        chats.sorted {
            let a = messages[$0.id]?.last?.id ?? .max, b = messages[$1.id]?.last?.id ?? .max
            return a == b ? $0.id > $1.id : a > b
        }
    }

    func list() throws -> [Chat] { lock.withLock { ordered() } }

    func select(_ id: Int64) throws {
        try lock.withLock {
            guard chats.contains(where: { $0.id == id }) else { throw DuskError.missingChat }
            current = id
        }
    }

    @discardableResult func newChat(project: Int64?, created: Int64?) throws -> Int64 {
        try lock.withLock {
            guard project == nil || catalog.contains(where: { $0.id == project }) else { throw DuskError.stale }
            let chat = Chat(id: nextChat, title: "", project: project, updated: created)
            nextChat += 1
            chats.append(chat)
            current = chat.id
            return chat.id
        }
    }

    func rename(_ id: Int64, title: String) throws {
        try lock.withLock {
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw DuskError.emptyTitle }
            chats[chats.firstIndex { $0.id == id }!].title = title
        }
    }

    private var folders: [Int64: String] = [:]

    func folder(chat: Int64) throws -> SessionFolder {
        lock.withLock { folders[chat].map { .ready($0) } ?? (messages[chat] == nil ? .pending : .none) }
    }

    func setFolder(chat: Int64, folder: String) throws { lock.withLock { folders[chat] = folder } }

    func pinChat(_ id: Int64, pinned: Bool) throws {
        try lock.withLock {
            guard let index = chats.firstIndex(where: { $0.id == id }) else { throw DuskError.missingChat }
            chats[index].pinned = pinned
        }
    }

    func delete(_ id: Int64) throws {
        lock.withLock {
            chats.removeAll { $0.id == id }
            messages[id] = nil
            policies[id] = nil
            if chats.isEmpty {
                chats.append(Chat(id: nextChat, title: ""))
                nextChat += 1
            }
            if current == id { current = ordered()[0].id }
        }
    }

    func history(_ chat: Int64) throws -> [Message] { lock.withLock { messages[chat] ?? [] } }

    func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?, created: Int64?) throws {
        lock.withLock {
            messages[chat, default: []].append(
                Message(role: role, content: content, detail: detail, elapsed: elapsed, id: nextMessage, created: created))
            nextMessage += 1
            if role == "user", let index = chats.firstIndex(where: { $0.id == chat }), chats[index].title.isEmpty {
                chats[index].title = String(content.prefix(48))
            }
        }
    }

    func lastMessage(_ chat: Int64) throws -> Int64 {
        try lock.withLock {
            guard let id = messages[chat]?.last?.id else { throw DuskError.stale }
            return id
        }
    }

    func pin(chat: Int64, message: Int64, pinned: Bool) throws {
        try lock.withLock {
            guard let index = messages[chat]?.firstIndex(where: { $0.id == message }) else { throw DuskError.stale }
            messages[chat]![index].pinned = pinned
        }
    }

    @discardableResult func fork(chat: Int64, through: Int64, title: String, created: Int64?) throws -> Int64 {
        try lock.withLock {
            guard let source = messages[chat], let index = source.firstIndex(where: { $0.id == through }) else {
                throw DuskError.stale
            }
            let copy = Chat(id: nextChat, title: title, project: chats.first { $0.id == chat }?.project)
            nextChat += 1
            chats.append(copy)
            messages[copy.id] = source[...index].map {
                var message = $0
                message.id = nextMessage
                nextMessage += 1
                return message
            }
            policies[copy.id] = policies[chat]
            boards[copy.id] = boards[chat]
            current = copy.id
            return copy.id
        }
    }

    func record(message: Int64, activity: ActivityStep) throws {
        try lock.withLock {
            for (chat, list) in messages {
                if let index = list.firstIndex(where: { $0.id == message }) {
                    messages[chat]![index].actions.append(activity)
                    return
                }
            }
            throw DuskError.stale
        }
    }

    func addAttachments(message: Int64, _ attachments: [DuskCore.Attachment]) throws {
        try lock.withLock {
            for (chat, list) in messages {
                if let index = list.firstIndex(where: { $0.id == message }) {
                    messages[chat]![index].attachments += attachments
                    return
                }
            }
            throw DuskError.stale
        }
    }

    func projects() throws -> [Project] { lock.withLock { catalog.sorted { $0.name.lowercased() < $1.name.lowercased() } } }
    func projectID(chat: Int64) throws -> Int64? { lock.withLock { chats.first { $0.id == chat }?.project } }

    func attach(chat: Int64, project: Int64?) throws {
        try lock.withLock {
            guard let index = chats.firstIndex(where: { $0.id == chat }),
                  project == nil || catalog.contains(where: { $0.id == project }) else { throw DuskError.stale }
            chats[index].project = project
        }
    }

    func saveProject(chat: Int64, project: Project) throws {
        try lock.withLock {
            if project.id == 0 {
                var created = project
                created.id = nextProject
                nextProject += 1
                catalog.append(created)
                chats[chats.firstIndex { $0.id == chat }!].project = created.id
            } else if let index = catalog.firstIndex(where: { $0.id == project.id }) {
                catalog[index].name = project.name
                catalog[index].note = project.note
            } else {
                throw DuskError.stale
            }
        }
    }

    @discardableResult func createProject(_ project: Project, created: Int64?) throws -> Int64 {
        let chat = try newChat(project: nil, created: created)
        try saveProject(chat: chat, project: project)
        return chat
    }

    func forgetProject(_ id: Int64) throws {
        lock.withLock {
            catalog.removeAll { $0.id == id }
            for index in chats.indices where chats[index].project == id { chats[index].project = nil }
        }
    }

    func policy(chat: Int64) throws -> Policy { lock.withLock { policies[chat] ?? .default } }
    func setPolicy(chat: Int64, policy: Policy) throws { lock.withLock { policies[chat] = policy } }

    private var boards: [Int64: [AgentTask]] = [:]
    func tasks(chat: Int64) throws -> [AgentTask] { lock.withLock { boards[chat] ?? [] } }
    func setTasks(chat: Int64, tasks: [AgentTask]) throws { lock.withLock { boards[chat] = tasks } }
}

/// One token per word.
struct WordCounter: TokenCounter {
    func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Keeps the last `policy.turns` messages (all for 0, none for -1) and whatever is pinned.
struct SimplePlanner: ContextPlanner {
    let tokens = WordCounter()

    func plan(settings: Settings, remote: Bool, history: [Message], project: Project?, policy: Policy,
              draft: Int) -> ContextPlan {
        let cut = policy.turns == 0 ? 0 : history.count - max(policy.turns, 0)
        let keep = history.indices.map { $0 >= cut || history[$0].pinned }
        let kept = zip(history, keep).filter(\.1).map(\.0)
        let usage = Usage(
            system: tokens.count(settings.prompt), tools: remote && settings.terminalTool ? 7 : 0,
            history: kept.reduce(0) { $0 + tokens.count($1.content) }, project: tokens.count(project?.note ?? ""),
            note: tokens.count(policy.note), reserve: settings.outputLimit, omitted: history.count - kept.count,
            pinned: kept.filter(\.pinned).reduce(0) { $0 + tokens.count($1.content) }, draft: draft)
        let prompt = [settings.prompt, project?.note ?? "", policy.note].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return ContextPlan(usage: usage, keep: keep, prompt: prompt)
    }

    func summaryInput(settings: Settings, history: [Message]) throws -> (settings: Settings, history: [Message]) {
        guard history.count >= 2 else { throw DuskError.shortHistory }
        var settings = settings
        settings.prompt = "notes"
        settings.terminalTool = false
        settings.stream = false
        return (settings, history)
    }

    func knownWindow(model: String) -> Int? { model.hasPrefix("gpt-4o") ? 128_000 : nil }
    func refusedWindow(message: String) -> Int? { nil }
}

struct NoMarkdown: MarkdownParser {
    func parse(_ text: String) -> [MarkdownBlock] { [MarkdownBlock(kind: "text", runs: [MarkdownRun(text: text)])] }
}

struct NoDiffer: Differ {
    func compare(before: [String: String], after: [String: String], partial: Bool) -> Changes {
        Changes(files: after.keys.sorted().map {
            FileDiff(path: $0, kind: "added", added: 1, removed: 0, patch: "", truncated: false)
        }, partial: partial)
    }
}

/// A provider whose completion is a closure; it records what it was asked.
final class ScriptedProvider: ChatProvider, @unchecked Sendable {
    typealias Script = @Sendable (CompletionRequest, CompletionHandlers) async throws -> String

    private let lock = NSLock()
    private var script: Script = { _, _ in "ok" }
    private var seen: [CompletionRequest] = []
    private var asked: [[String]] = []

    var requests: [CompletionRequest] { lock.withLock { seen } }
    /// Endpoint and key of every catalog request.
    var catalogs: [[String]] { lock.withLock { asked } }

    func run(_ script: @escaping Script) { lock.withLock { self.script = script } }

    func complete(_ request: CompletionRequest, handlers: CompletionHandlers) async throws -> String {
        let script = lock.withLock {
            seen.append(request)
            return self.script
        }
        return try await script(request, handlers)
    }

    func models(endpoint: String, key: String) async throws -> [ModelInfo] {
        lock.withLock { asked.append([endpoint, key]) }
        return [ModelInfo(id: "test", limit: 4096)]
    }

    func tools() -> String { "[]" }
}

/// Something a script waits for and a test opens. Waiting ends when the task is cancelled.
struct Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream() }

    func open() { continuation.finish() }

    func wait() async throws {
        for await _ in stream {}
        try Task.checkCancellation()
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var isRaised: Bool { lock.withLock { raised } }
    func raise() { lock.withLock { raised = true } }
}

/// Thrown by `eventually` when no answer comes.
private struct Timeout: Error {}

/// Ask again until there is an answer, as the Android UI polled.
func eventually<T>(_ probe: () async throws -> T?) async throws -> T {
    for _ in 0..<5000 {
        if let value = try await probe() { return value }
        try await Task.sleep(for: .milliseconds(2))
    }
    throw Timeout()
}

let endpoint = "https://example.test/v1"

struct Fixture {
    let store = MemoryStore()
    let provider = ScriptedProvider()
    let engine: Engine

    /// An engine with its database open. `stats` false is the Android "plugin failed" case.
    /// `access` is the app's default access mode (`ToolServices.defaultAccess`).
    init(stats: Bool = false, incidents: (any IncidentSink)? = nil, tools: ToolCatalog = .standard,
         folders: ChatFolders? = nil, catalog: CatalogLibrary? = nil, access: String = "ask",
         jobs: JobBook = JobBook(), agents: AgentBook = AgentBook()) async throws {
        let store = store
        engine = Engine(dependencies: Engine.Dependencies(
            openStore: { _ in store }, provider: provider, tokens: WordCounter(), planner: SimplePlanner(),
            markdown: NoMarkdown(), differ: NoDiffer(),
            textStats: { stats ? Int64($0.unicodeScalars.count) : nil }, folders: folders, catalog: catalog,
            incidents: incidents, tools: tools,
            services: ToolServices(secrets: MemorySecretStore(), openURL: { _, _ in .declined }, defaultAccess: { access }),
            jobs: jobs, agents: agents))
        _ = try await engine.execute(.open(path: ":memory:", plugins: ""))
    }

    @discardableResult
    func connect(_ change: (inout Settings) -> Void = { _ in }, key: String? = "private-test-key") async throws -> Snapshot {
        var settings = Settings(endpoint: endpoint, remoteModel: "test", terminalTool: true)
        change(&settings)
        return try await engine.execute(.configure(settings: settings, remote: true, key: key))
    }

    func refresh() async throws -> Snapshot { try await engine.execute(.refresh) }

    /// The command the turn waits on.
    func command() async throws -> Command {
        try await eventually { try await refresh().command }
    }

    /// The state once the turn is over.
    func idle() async throws -> Snapshot {
        try await eventually {
            let state = try await refresh()
            return state.generating == nil ? state : nil
        }
    }

    /// A stream that is already registered, so nothing the turn says is missed.
    func updates() async throws -> AsyncStream<EngineUpdate> {
        let before = await engine.subscriberCount
        let stream = engine.updates()
        _ = try await eventually { await engine.subscriberCount > before ? true : nil }
        return stream
    }
}

func call(_ id: Int64, _ text: String, step: Int64 = 1, position: Int = 1, batch: Int = 1, note: String? = nil) -> Command {
    Command(id: id, text: text, server: endpoint, timeout: 10, step: step, position: position, batch: batch, note: note)
}

func code(_ work: () async throws -> some Sendable) async -> String? {
    do {
        _ = try await work()
        return nil
    } catch {
        return (error as? DuskError)?.code ?? "\(error)"
    }
}
