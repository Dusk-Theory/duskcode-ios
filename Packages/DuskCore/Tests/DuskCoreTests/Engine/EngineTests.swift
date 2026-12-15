// Port of the tests in native/src/app.rs and, at the engine level, of the agent loop
// behaviour pinned by native/src/provider/tests.rs. Every dependency is a fake.
import Foundation
import Testing
@testable import DuskCore

// MARK: - Fakes

/// An in-memory `ChatStore` with the documented behaviour and none of the validation.
private final class MemoryStore: ChatStore, @unchecked Sendable {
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

    @discardableResult func newChat() throws -> Int64 {
        lock.withLock {
            let chat = Chat(id: nextChat, title: "", project: chats.first { $0.id == current }?.project)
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

    func append(chat: Int64, role: String, content: String, detail: String, elapsed: Int64?) throws {
        lock.withLock {
            messages[chat, default: []].append(
                Message(role: role, content: content, detail: detail, elapsed: elapsed, id: nextMessage))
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

    @discardableResult func fork(chat: Int64, through: Int64, title: String) throws -> Int64 {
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

    func forgetProject(_ id: Int64) throws {
        lock.withLock {
            catalog.removeAll { $0.id == id }
            for index in chats.indices where chats[index].project == id { chats[index].project = nil }
        }
    }

    func policy(chat: Int64) throws -> Policy { lock.withLock { policies[chat] ?? .default } }
    func setPolicy(chat: Int64, policy: Policy) throws { lock.withLock { policies[chat] = policy } }
}

/// One token per word.
private struct WordCounter: TokenCounter {
    func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Keeps the last `policy.turns` messages (all for 0, none for -1) and whatever is pinned.
private struct SimplePlanner: ContextPlanner {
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

private struct NoMarkdown: MarkdownParser {
    func parse(_ text: String) -> [MarkdownBlock] { [MarkdownBlock(kind: "text", runs: [MarkdownRun(text: text)])] }
}

private struct NoDiffer: Differ {
    func compare(before: [String: String], after: [String: String], partial: Bool) -> Changes {
        Changes(files: after.keys.sorted().map {
            FileDiff(path: $0, kind: "added", added: 1, removed: 0, patch: "", truncated: false)
        }, partial: partial)
    }
}

/// A provider whose completion is a closure; it records what it was asked.
private final class ScriptedProvider: ChatProvider, @unchecked Sendable {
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

    func tools(termux: Bool) -> String { "[]" }
}

/// Something a script waits for and a test opens. Waiting ends when the task is cancelled.
private struct Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream() }

    func open() { continuation.finish() }

    func wait() async throws {
        for await _ in stream {}
        try Task.checkCancellation()
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var isRaised: Bool { lock.withLock { raised } }
    func raise() { lock.withLock { raised = true } }
}

private struct Timeout: Error {}

/// Ask again until there is an answer, as the Android UI polled.
private func eventually<T>(_ probe: () async throws -> T?) async throws -> T {
    for _ in 0..<5000 {
        if let value = try await probe() { return value }
        try await Task.sleep(for: .milliseconds(2))
    }
    throw Timeout()
}

private let endpoint = "https://example.test/v1"

private struct Fixture {
    let store = MemoryStore()
    let provider = ScriptedProvider()
    let engine: Engine

    /// An engine with its database open. `stats` false is the Android "plugin failed" case.
    init(stats: Bool = false) async throws {
        let store = store
        engine = Engine(dependencies: Engine.Dependencies(
            openStore: { _ in store }, provider: provider, tokens: WordCounter(), planner: SimplePlanner(),
            markdown: NoMarkdown(), differ: NoDiffer(),
            textStats: { stats ? Int64($0.unicodeScalars.count) : nil }))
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

private func call(_ id: Int64, _ text: String, step: Int64 = 1, position: Int = 1, batch: Int = 1) -> Command {
    Command(id: id, text: text, server: endpoint, termux: true, timeout: 10, step: step, position: position, batch: batch)
}

private func code(_ work: () async throws -> some Sendable) async -> String? {
    do {
        _ = try await work()
        return nil
    } catch {
        return (error as? DuskError)?.code ?? "\(error)"
    }
}

// MARK: - app.rs

@Test func incrementalReceiptStaysLocalAndStaleResultsAreRejected() async throws {
    let f = try await Fixture()
    try await f.connect()
    let chat = try await f.engine.execute(.saveProject(
        chat: 1, project: Project(id: 0, name: "Demo", path: "demo", termux: true, note: ""))).active
    f.provider.run { _, handlers in
        let output = try await handlers.ask(call(12, "sample", step: 2, position: 2, batch: 2))
        guard output == "approved output" else { throw DuskError("wrong output") }
        await handlers.event(.meter(input: 100, output: 8))
        await handlers.event(.meter(input: 180, output: 15))
        return "done"
    }
    let message = try #require(try await f.engine.execute(.send(text: "task")).messages.first).id
    let command = try await f.command()
    #expect(command.message == message)
    #expect(command.root == "demo")
    #expect(command.step == 2 && command.position == 2 && command.batch == 2)
    #expect(await code { try await f.engine.submit(ToolResult(id: 11, output: "wrong")) } == "dusk.stale")
    let report = Report(elapsed: 20, code: 0, changes: f.engine.diff(before: [:], after: ["app.txt": "private diff"], partial: false))
    let receipt = try await f.engine.submit(ToolResult(id: 12, output: "approved output", report: report, incremental: true))
    #expect(receipt.chat == chat && receipt.message == message)
    #expect(receipt.live == 3)
    #expect(receipt.action.report.changes?.files.first?.path == "app.txt")
    #expect(receipt.action == ActivityStep(command: "sample", termux: true, path: "demo", output: "approved output",
                                           stopped: false, report: report))
    #expect(await code { try await f.engine.submit(ToolResult(id: 12, output: "duplicate")) } != nil)
    let saved = try await f.idle()
    #expect(saved.messages[0].actions == [receipt.action])
    #expect(saved.messages[1].content == "done")
    #expect(saved.messages[1].detail == "dusk.meter:280:23:test")
    #expect(saved.messages[1].elapsed != nil)
    #expect(saved.command == nil && saved.error == nil && saved.usage.live == 0)
    #expect(await code { try await f.engine.submit(ToolResult(id: 12, output: "late")) } == "dusk.finished")
}

@Test func offlineNeverFabricatesAnAnswer() async throws {
    let f = try await Fixture()
    let initial = try await f.refresh()
    #expect(initial.messages.isEmpty)
    #expect(await code { try await f.engine.execute(.send(text: "Привет")) } == "dusk.no_provider")
    #expect(try f.store.history(initial.active).isEmpty)
    #expect(f.provider.requests.isEmpty)
    // A new chat is not started while the active one is still empty.
    #expect(try await f.engine.execute(.new).active == initial.active)
    try f.store.append(chat: initial.active, role: "user", content: "Сохранить", detail: "", elapsed: nil)
    let chat = try await f.engine.execute(.new)
    #expect(chat.active != initial.active)
    #expect(try await f.engine.execute(.delete).active == initial.active)
    #expect(try await f.engine.execute(.delete).messages.isEmpty)
}

@Test func modelChangeAndServerLimit() async throws {
    let f = try await Fixture()
    var settings = Settings(endpoint: "https://example.org/v1", remoteModel: "gpt-4o")
    let known = try await f.engine.execute(.configure(settings: settings, remote: true, key: nil))
    #expect(known.settings.autoLimit == 128_000)
    #expect(known.settings.limitSource == "family")
    let small = try await f.engine.execute(.catalogLimit(endpoint: settings.endpoint, model: settings.remoteModel, limit: 256))
    #expect(small.settings.autoLimit == 256)
    #expect(small.settings.limitSource == "catalog")
    #expect(try await f.engine.execute(.catalogLimit(endpoint: settings.endpoint, model: "other", limit: 9)).settings.autoLimit == 256)
    #expect(try await f.engine.execute(.catalogLimit(endpoint: settings.endpoint, model: "gpt-4o", limit: 0)).settings.autoLimit == 256)
    #expect(await code { try await f.engine.execute(.send(text: String(repeating: "large ", count: 500))) } == "dusk.context_full")
    #expect(try await f.refresh().messages.isEmpty)
    settings.remoteModel = "unknown"
    let changed = try await f.engine.execute(.configure(settings: settings, remote: true, key: nil))
    #expect(changed.settings.autoLimit == 0)
    #expect(changed.settings.limitSource == "")
}

@Test func keyIsNotSerializedOrReusedForADifferentServer() async throws {
    let f = try await Fixture()
    var settings = try f.store.settings()
    settings.remoteModel = "llm"
    for bad in ["http://example.org", "https://user:key@example.org", "https://example.org/?key=secret"] {
        settings.endpoint = bad
        #expect(await code { try await f.engine.execute(.configure(settings: settings, remote: true, key: "k")) } != nil)
    }
    #expect(try await f.refresh().remote == false)
    settings.endpoint = "https://example.org/v1"
    let state = try await f.engine.execute(.configure(settings: settings, remote: true, key: "private-test-key"))
    #expect(state.hasKey && state.remote)
    #expect(!String(decoding: try JSONEncoder().encode(state), as: UTF8.self).contains("private-test-key"))
    // The same server keeps the key in memory when none is given.
    #expect(try await f.engine.execute(.configure(settings: settings, remote: true, key: nil)).hasKey)
    _ = try await f.engine.models(endpoint: settings.endpoint, key: nil)
    _ = try await f.engine.models(endpoint: "https://elsewhere.test/v1", key: nil)
    _ = try await f.engine.models(endpoint: "https://elsewhere.test/v1", key: "typed")
    #expect(f.provider.catalogs == [[settings.endpoint, "private-test-key"], ["https://elsewhere.test/v1", ""],
                                    ["https://elsewhere.test/v1", "typed"]])
    settings.endpoint = "https://example.com/v1"
    #expect(try await f.engine.execute(.configure(settings: settings, remote: true, key: nil)).hasKey == false)
    // Disconnecting forgets the key as well.
    _ = try await f.engine.execute(.configure(settings: settings, remote: true, key: "again"))
    let offline = try await f.engine.execute(.configure(settings: settings, remote: false, key: "ignored"))
    #expect(!offline.hasKey && !offline.remote)
}

// MARK: - provider/tests.rs at the engine level

@Test func requestWaitsForReviewAndResumesWithToolResult() async throws {
    let f = try await Fixture(stats: true)
    try await f.connect()
    f.provider.run { request, handlers in
        guard request.settings.terminalTool, request.key == "private-test-key" else { throw DuskError("bad request") }
        let output = try await handlers.ask(call(1, "pwd"))
        guard output == "reviewed" else { throw DuskError("bad output") }
        await handlers.event(.delta("Готово"))
        return "Готово"
    }
    let started = try await f.engine.execute(.send(text: "  где я?  "))
    #expect(started.generating == started.active)
    #expect(started.messages.map(\.content) == ["где я?"])
    #expect(started.chats.first?.title == "где я?")
    let command = try await f.command()
    #expect(command.text == "pwd" && command.root == "" && command.message == started.messages[0].id)
    // Nobody answers: the turn waits for as long as it takes, whatever the command budget.
    try await Task.sleep(for: .milliseconds(30))
    let waiting = try await f.refresh()
    #expect(waiting.generating == waiting.active && waiting.command == command && waiting.elapsed > 0)
    let answered = try await f.engine.execute(.toolResult(ToolResult(id: command.id, output: "reviewed")))
    #expect(answered.command == nil)
    #expect(answered.messages[0].actions.map(\.output) == ["reviewed"])
    let done = try await f.idle()
    #expect(done.messages.map(\.content) == ["где я?", "Готово"])
    #expect(done.messages[1].detail == "dusk.stats:6:2:test")
    #expect(done.partial.isEmpty && done.elapsed == 0)
    let request = try #require(f.provider.requests.first)
    #expect(request.history == [Message(role: "user", content: "где я?")])
    #expect(request.trimAt == 85)
}

@Test(.timeLimit(.minutes(1))) func twoHundredRoundsOfOrderedBatches() async throws {
    let rounds = 200
    let f = try await Fixture()
    try await f.connect { $0.steps = 0 }
    f.provider.run { _, handlers in
        var step: Int64 = 0
        for round in 1...rounds {
            for position in 1...2 {
                step += 1
                let output = try await handlers.ask(call(1000 + step, "cmd-\(step)", step: step, position: position, batch: 2))
                guard output == "done-\(step)" else { throw DuskError("out of order") }
            }
            if round % 50 == 0 { await handlers.event(.toolWindow(10)) }
        }
        return "finished"
    }
    let updates = try await f.updates()
    var state = try await f.engine.execute(.send(text: "go"))
    var count: Int64 = 0
    var trims = 0
    var last = 0
    loop: for await update in updates {
        switch update {
        case let .progress(progress):
            if progress.live < last { trims += 1 }
            last = progress.live
            state = state.applying(progress)
            guard let command = progress.command, command.id == 1001 + count else { continue }
            count += 1
            #expect(command.text == "cmd-\(count)" && command.step == count && command.batch == 2)
            #expect(command.position == 1 + Int(count - 1) % 2)
            let receipt = try await f.engine.submit(ToolResult(id: command.id, output: "done-\(count)", incremental: true))
            #expect(receipt.live == last + 2)
            last = receipt.live
            state = state.applying(receipt)
        case let .snapshot(snapshot):
            #expect(state.messages[0].actions == snapshot.messages[0].actions)
            state = snapshot
            break loop
        }
    }
    #expect(count == Int64(2 * rounds))
    #expect(trims == rounds / 50)
    #expect(state.generating == nil && state.error == nil && state.usage.live == 0)
    #expect(state.messages[0].actions.map(\.command) == (1...2 * rounds).map { "cmd-\($0)" })
    #expect(state.messages.last?.content == "finished")
}

// MARK: - Turns

@Test func streamedTextIsCoalescedAndComplete() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, handlers in
        for index in 0..<300 { await handlers.event(.delta("w\(index) ")) }
        try await gate.wait()
        return (0..<300).map { "w\($0) " }.joined()
    }
    let updates = try await f.updates()
    let chat = try await f.engine.execute(.send(text: "write")).active
    let whole = (0..<300).map { "w\($0) " }.joined()
    var seen = 0
    for await update in updates {
        guard case let .progress(progress) = update else { break }
        seen += 1
        #expect(progress.chat == chat && whole.hasPrefix(progress.partial))
        if progress.partial == whole { gate.open() }
    }
    #expect(seen > 0 && seen < 150)
    #expect(try await f.idle().messages.last?.content == whole)
}

@Test func aSubscriberThatJoinsLateGetsTheCurrentProgress() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        await handlers.event(.delta("so far"))
        await handlers.event(.toolWindow(42))
        return try await handlers.ask(call(5, "ls"))
    }
    _ = try await f.engine.execute(.send(text: "look"))
    let command = try await f.command()
    var iterator = try await f.updates().makeAsyncIterator()
    guard case let .progress(progress) = await iterator.next() else {
        Issue.record("no progress")
        return
    }
    #expect(progress.partial == "so far" && progress.live == 42 && progress.command == command)
    #expect(try await f.refresh().applying(progress).usage.live == 42)
    _ = try await f.engine.submit(ToolResult(id: 5, output: "answer"))
    var end: Snapshot?
    while let update = await iterator.next() {
        if case let .snapshot(snapshot) = update {
            end = snapshot
            break
        }
    }
    #expect(end?.messages.last?.content == "answer")
    #expect(end?.generating == nil)
}

@Test func stopKeepsThePartialAnswerAndRecordsThePendingCommand() async throws {
    let f = try await Fixture()
    try await f.connect()
    let cancelled = Flag()
    f.provider.run { _, handlers in
        await handlers.event(.delta("half an answer"))
        do {
            return try await handlers.ask(call(7, "sleep 100"))
        } catch {
            if error is CancellationError, Task.isCancelled { cancelled.raise() }
            // A provider that goes on after the stop is not listened to any more.
            await handlers.event(.delta(" and more"))
            _ = try? await handlers.ask(call(8, "rm -rf ."))
            throw error
        }
    }
    _ = try await f.engine.execute(.send(text: "work"))
    _ = try await f.command()
    let stopped = try await f.engine.execute(.stop)
    #expect(stopped.generating == nil && stopped.command == nil && stopped.partial.isEmpty && stopped.error == nil)
    #expect(stopped.messages.map(\.content) == ["work", "half an answer"])
    #expect(stopped.messages[1].detail == "dusk.stopped")
    #expect(stopped.messages[0].actions == [ActivityStep(command: "sleep 100", termux: true, path: "", output: "", stopped: true)])
    #expect(await code { try await f.engine.submit(ToolResult(id: 7, output: "late")) } == "dusk.finished")
    _ = try await eventually { cancelled.isRaised ? true : nil }
    try await Task.sleep(for: .milliseconds(20))
    let later = try await f.engine.execute(.stop)
    #expect(later.messages == stopped.messages && later.error == nil && later.command == nil)
    // The engine is free for the next turn.
    f.provider.run { _, _ in "second" }
    _ = try await f.engine.execute(.send(text: "again"))
    #expect(try await f.idle().messages.last?.content == "second")
}

@Test func stopWithoutTextStoresNothing() async throws {
    let f = try await Fixture()
    try await f.connect()
    let gate = Gate()
    f.provider.run { _, _ in
        try await gate.wait()
        return "never"
    }
    _ = try await f.engine.execute(.send(text: "work"))
    let stopped = try await f.engine.execute(.stop)
    #expect(stopped.messages.map(\.content) == ["work"] && stopped.messages[0].actions.isEmpty)
    #expect(try await f.engine.execute(.stop).messages.count == 1)
}

@Test func oneTurnContinuesWhileTheUserSwitchesChats() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        await handlers.event(.delta("thinking"))
        let output = try await handlers.ask(call(3, "make"))
        await handlers.event(.toolWindow(9))
        return "built: \(output)"
    }
    let first = try await f.engine.execute(.send(text: "build it")).active
    let command = try await f.command()
    let watching = try await f.refresh()
    #expect(watching.partial == "thinking" && watching.generating == first)

    let other = try await f.engine.execute(.new)
    #expect(other.active != first && other.generating == first)
    #expect(other.partial.isEmpty && other.usage.live == 0 && other.messages.isEmpty)
    #expect(other.command == command)
    // Only one request runs at a time, and projects stay as they are meanwhile.
    #expect(await code { try await f.engine.execute(.send(text: "me too")) } == "dusk.busy")
    #expect(try f.store.history(other.active).isEmpty)
    let project = Project(id: 0, name: "P", path: "p", termux: false, note: "")
    #expect(await code { try await f.engine.execute(.saveProject(chat: other.active, project: project)) } == "dusk.busy")
    #expect(await code { try await f.engine.execute(.attach(chat: other.active, project: nil)) } == "dusk.busy")
    #expect(await code { try await f.engine.execute(.forgetProject(id: 1)) } == "dusk.busy")
    #expect(await code { try await f.engine.summarize(chat: other.active, endpoint: endpoint, model: "test") } == "dusk.stale")
    #expect(try await f.engine.execute(.rename(text: "Elsewhere")).chats.contains { $0.title == "Elsewhere" })

    // The command is answered from the other chat; the receipt names the chat it belongs to.
    let receipt = try await f.engine.submit(ToolResult(id: 3, output: "ok"))
    #expect(receipt.chat == first)
    #expect(try await f.refresh().applying(receipt).messages.isEmpty)
    let done = try await f.idle()
    #expect(done.active == other.active && done.messages.isEmpty)
    let back = try await f.engine.execute(.select(id: first))
    #expect(back.messages.map(\.content) == ["build it", "built: ok"])
    #expect(back.messages[0].actions.count == 1)
}

@Test func deletingTheChatAbandonsItsTurn() async throws {
    let f = try await Fixture()
    try await f.connect()
    let cancelled = Flag()
    f.provider.run { _, handlers in
        await handlers.event(.delta("lost"))
        do {
            return try await handlers.ask(call(4, "ls"))
        } catch {
            cancelled.raise()
            throw error
        }
    }
    let first = try await f.engine.execute(.send(text: "one")).active
    _ = try await f.command()
    // Deleting another chat leaves the turn alone.
    let other = try await f.engine.execute(.new).active
    #expect(try await f.engine.execute(.delete).generating == first)
    #expect(cancelled.isRaised == false)
    let deleted = try await f.engine.execute(.delete)
    #expect(deleted.generating == nil && deleted.command == nil && deleted.messages.isEmpty)
    #expect(deleted.active != first && deleted.active != other)
    _ = try await eventually { cancelled.isRaised ? true : nil }
    #expect(try await f.refresh().error == nil)
    #expect(try f.store.history(first).isEmpty)
}

@Test func aFailedTurnIsReportedOnce() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, handlers in
        await handlers.event(.delta("partial text"))
        throw DuskError.status(401)
    }
    // Nobody listens: the next request brings the diagnostic.
    _ = try await f.engine.execute(.send(text: "one"))
    let failed = try await eventually {
        let state = try await f.refresh()
        return state.generating == nil ? state : nil
    }
    #expect(failed.error == "dusk.status:401")
    #expect(failed.messages.map(\.content) == ["one"])
    #expect(try await f.refresh().error == nil)

    // Somebody listens: the update brings it, and no request repeats it.
    struct Plain: LocalizedError { var errorDescription: String? { "The model is overloaded" } }
    f.provider.run { _, _ in throw Plain() }
    var iterator = try await f.updates().makeAsyncIterator()
    _ = try await f.engine.execute(.send(text: "two"))
    var end: Snapshot?
    while let update = await iterator.next() {
        if case let .snapshot(snapshot) = update {
            end = snapshot
            break
        }
    }
    #expect(end?.error == "The model is overloaded")
    #expect(end?.generating == nil && end?.messages.count == 2)
    #expect(try await f.refresh().error == nil)

    // A request that fails does not swallow the diagnostic.
    iterator = AsyncStream<EngineUpdate> { $0.finish() }.makeAsyncIterator()
    _ = try await eventually { await f.engine.subscriberCount == 0 ? true : nil }
    f.provider.run { _, _ in throw CancellationError() }
    _ = try await f.engine.execute(.send(text: "three"))
    _ = try await eventually { try f.store.history(1).count == 3 && f.provider.requests.count == 3 ? true : nil }
    try await Task.sleep(for: .milliseconds(20))
    #expect(await code { try await f.engine.execute(.select(id: 99)) } == "dusk.missing_chat")
    #expect(try await f.refresh().error == "dusk.interrupted")
}

@Test func theServersWindowIsRememberedAndOutranksTheCatalog() async throws {
    let f = try await Fixture()
    let settings = try await f.connect { $0.remoteModel = "gpt-4o" }.settings
    #expect(settings.limitSource == "family")
    f.provider.run { _, handlers in
        await handlers.event(.window(8192))
        throw DuskError.window(8192)
    }
    _ = try await f.engine.execute(.send(text: "hello"))
    let failed = try await eventually {
        let state = try await f.refresh()
        return state.generating == nil ? state : nil
    }
    #expect(failed.error == "dusk.window:8192")
    #expect(failed.settings.autoLimit == 8192 && failed.settings.limitSource == "server")
    let catalog = try await f.engine.execute(.catalogLimit(endpoint: endpoint, model: "gpt-4o", limit: 128_000))
    #expect(catalog.settings.autoLimit == 8192)
    var typed = settings
    typed.autoLimit = 32_000
    #expect(try await f.engine.execute(.configure(settings: typed, remote: true, key: nil)).settings.autoLimit == 8192)
    // A manual window is kept for a model the server said nothing about.
    typed.remoteModel = "custom"
    #expect(try await f.engine.execute(.configure(settings: typed, remote: true, key: nil)).settings.autoLimit == 0)
    typed.autoLimit = 32_000
    typed.limitSource = ""
    let manual = try await f.engine.execute(.configure(settings: typed, remote: true, key: nil)).settings
    #expect(manual.autoLimit == 32_000 && manual.limitSource == "")

    // The window of a model the user has left meanwhile is not written to the new one.
    let gate = Gate()
    f.provider.run { _, handlers in
        try await gate.wait()
        await handlers.event(.window(1000))
        throw DuskError.window(1000)
    }
    _ = try await f.engine.execute(.send(text: "again"))
    typed.remoteModel = "another"
    _ = try await f.engine.execute(.configure(settings: typed, remote: true, key: nil))
    gate.open()
    #expect(try await f.idle().settings.limitSource == "")
}

@Test func theRequestFollowsThePlanThePolicyAndTheProject() async throws {
    let f = try await Fixture()
    try await f.connect { $0.prompt = "system"; $0.termux = false }
    for text in ["first", "second", "third"] {
        f.provider.run { _, _ in "re: \(text)" }
        _ = try await f.engine.execute(.send(text: text))
        _ = try await f.idle()
    }
    let chat = try await f.refresh()
    let project = Project(id: 0, name: "Demo", path: "apps/demo", termux: true, note: "use make")
    _ = try await f.engine.execute(.saveProject(chat: chat.active, project: project))
    _ = try await f.engine.execute(.pin(chat: chat.active, id: chat.messages[0].id, pinned: true))
    #expect(await code { try await f.engine.execute(.pin(chat: 77, id: chat.messages[0].id, pinned: true)) } == "dusk.stale")
    #expect(await code { try await f.engine.execute(.context(chat: 77, policy: .default)) } == "dusk.stale")
    let policy = Policy(turns: 2, threshold: 60, note: "be brief")
    let planned = try await f.engine.execute(.context(chat: chat.active, policy: policy))
    #expect(planned.policy == policy && planned.usage.omitted == 3 && planned.usage.pinned == 1)
    #expect(planned.project?.path == "apps/demo" && planned.shell)

    let estimate = try await f.engine.estimate(chat: chat.active, text: "  three more words \n")
    #expect(estimate.draft == 3 && estimate.history == planned.usage.history && estimate.tools == 7)

    f.provider.run { _, handlers in try await handlers.ask(call(1, "make")) }
    _ = try await f.engine.execute(.send(text: "fourth"))
    let command = try await f.command()
    #expect(command.root == "apps/demo")
    _ = try await f.engine.submit(ToolResult(id: 1, output: String(repeating: "é", count: 5000)))
    let done = try await f.idle()
    #expect(done.messages[6].actions[0].output.unicodeScalars.count == 4096)
    #expect(done.messages[6].actions[0].path == "apps/demo")
    #expect(done.messages[7].content.unicodeScalars.count == 5000)

    let request = try #require(f.provider.requests.last)
    #expect(request.history.map(\.content) == ["first", "third", "re: third", "fourth"])
    #expect(request.trimAt == 60)
    #expect(request.settings.prompt == "system\n\nuse make\n\nbe brief")
    #expect(request.settings.termux)
    // The stored settings are untouched by what one request needed.
    #expect(done.settings.prompt == "system" && done.settings.termux == false)

    // Nothing but the new message when the policy sends no history.
    _ = try await f.engine.execute(.pin(chat: chat.active, id: chat.messages[0].id, pinned: false))
    _ = try await f.engine.execute(.context(chat: chat.active, policy: Policy(turns: -1, threshold: 0)))
    _ = try await f.engine.execute(.forgetProject(id: 1))
    f.provider.run { _, _ in "alone" }
    _ = try await f.engine.execute(.send(text: "fifth"))
    _ = try await f.idle()
    let bare = try #require(f.provider.requests.last)
    #expect(bare.history.map(\.content) == ["fifth"] && bare.trimAt == 0 && bare.settings.termux == false)
}

@Test func forkProjectsAndChatsFollowTheStore() async throws {
    let f = try await Fixture()
    try await f.connect()
    f.provider.run { _, _ in "answer" }
    let first = try await f.engine.execute(.send(text: "question"))
    let done = try await f.idle()
    #expect(await code { try await f.engine.execute(.fork(chat: 55, id: done.messages[0].id, title: "x")) } == "dusk.stale")
    let fork = try await f.engine.execute(.fork(chat: first.active, id: done.messages[0].id, title: "Branch"))
    #expect(fork.active != first.active && fork.messages.map(\.content) == ["question"])
    #expect(fork.chats.first { $0.id == fork.active }?.title == "Branch")

    let saved = try await f.engine.execute(.saveProject(
        chat: fork.active, project: Project(id: 0, name: "Demo", path: "demo", termux: true, note: "")))
    let project = try #require(saved.project)
    #expect(await code { try await f.engine.execute(.attach(chat: first.active, project: project.id)) } == "dusk.busy")
    _ = try await f.engine.execute(.select(id: first.active))
    #expect(try await f.engine.execute(.attach(chat: first.active, project: project.id)).root == "demo")
    #expect(try await f.engine.execute(.attach(chat: first.active, project: nil)).project == nil)
    let forgotten = try await f.engine.execute(.forgetProject(id: project.id))
    #expect(forgotten.projects.isEmpty && forgotten.chats.allSatisfy { $0.project == nil })
    #expect(await code { try await f.engine.execute(.rename(text: "  ")) } == "dusk.empty_title")
    #expect(await code { try await f.engine.execute(.select(id: 404)) } == "dusk.missing_chat")
}

@Test func summarizeAsksWithoutToolsAndOnlyForTheCurrentSetup() async throws {
    let f = try await Fixture()
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: endpoint, model: "test") } == "dusk.stale")
    try await f.connect()
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: endpoint, model: "test") } == "dusk.short_history")
    f.provider.run { _, _ in "answer" }
    _ = try await f.engine.execute(.send(text: "question"))
    _ = try await f.idle()
    #expect(await code { try await f.engine.summarize(chat: 2, endpoint: endpoint, model: "test") } == "dusk.stale")
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: endpoint, model: "old") } == "dusk.stale")
    #expect(await code { try await f.engine.summarize(chat: 1, endpoint: "https://old.test", model: "test") } == "dusk.stale")
    let gate = Gate()
    f.provider.run { request, handlers in
        try await gate.wait()
        guard await code({ try await handlers.ask(call(1, "ls")) }) == "dusk.unknown_tool" else { return "tools" }
        return "notes for \(request.history.count) messages"
    }
    async let notes = f.engine.summarize(chat: 1, endpoint: endpoint, model: "test")
    _ = try await eventually { f.provider.requests.count == 2 ? true : nil }
    // The engine answers other requests while the provider writes.
    let meanwhile = try await f.engine.execute(.zoom(percent: 120))
    #expect(meanwhile.settings.zoom == 120 && meanwhile.generating == nil)
    gate.open()
    #expect(try await notes == "notes for 2 messages")
    let request = try #require(f.provider.requests.last)
    #expect(request.settings.prompt == "notes" && !request.settings.terminalTool && request.key == "private-test-key")
    #expect(try await f.refresh().messages.count == 2)
}

@Test func requestsNeedAnOpenDatabaseAndValidValues() async throws {
    let closed = Engine(dependencies: Engine.Dependencies(
        openStore: { _ in throw DuskError("no disk") }, provider: ScriptedProvider(), tokens: WordCounter(),
        planner: SimplePlanner(), markdown: NoMarkdown(), differ: NoDiffer(), textStats: { _ in nil }))
    #expect(await code { try await closed.execute(.refresh) } == "dusk.not_open")
    #expect(await code { try await closed.submit(ToolResult(id: 1, output: "")) } == "dusk.not_open")
    #expect(await code { try await closed.estimate(chat: 1, text: "") } == "dusk.not_open")
    #expect(await code { try await closed.models(endpoint: endpoint, key: nil) } == "dusk.not_open")
    #expect(await code { try await closed.execute(.open(path: "x", plugins: "")) } == "no disk")
    #expect(closed.count("one two") == 2 && closed.markdown("a").count == 1)

    let f = try await Fixture()
    #expect(try await f.engine.execute(.open(path: "other", plugins: "")).active == 1)
    #expect(try await f.engine.execute(.poll) == f.refresh())
    for direct: Request in [.count(text: ""), .markdown(text: ""), .estimate(chat: 1, text: ""), .models(endpoint: "", key: nil),
                            .summarize(chat: 1, endpoint: "", model: ""), .diff(before: [:], after: [:], partial: false)] {
        #expect(await code { try await f.engine.execute(direct) } == "dusk.unavailable")
    }
    #expect(await code { try await f.engine.execute(.zoom(percent: 30)) } == "dusk.invalid_zoom")
    #expect(try await f.engine.execute(.zoom(percent: 65)).settings.zoom == 65)
    #expect(await code { try await f.engine.execute(.configure(settings: Settings(effort: "none"), remote: false, key: nil)) }
        == "dusk.invalid_effort")
    #expect(await code { try await f.engine.execute(.configure(settings: Settings(endpoint: endpoint), remote: true, key: nil)) }
        == "dusk.model_required")
    #expect(await code { try await f.engine.submit(ToolResult(id: 1, output: "")) } == "dusk.finished")
    try await f.connect()
    #expect(await code { try await f.engine.execute(.send(text: " \n ")) } == "dusk.empty_message")
    #expect(try await f.engine.execute(.stop).generating == nil)
}

@Test func anEngineThatGoesAwayEndsItsTurnAndItsStreams() async throws {
    let cancelled = Flag()
    var fixture: Fixture? = try await Fixture()
    try await fixture?.connect()
    fixture?.provider.run { _, handlers in
        do {
            return try await handlers.ask(call(1, "ls"))
        } catch {
            cancelled.raise()
            throw error
        }
    }
    let updates = try #require(try await fixture?.updates())
    _ = try await fixture?.engine.execute(.send(text: "go"))
    _ = try await fixture?.command()
    fixture = nil
    for await _ in updates {}
    _ = try await eventually { cancelled.isRaised ? true : nil }
}
