// The public API below is the contract with the app; keep it stable.
import Foundation

/// The core of the app: one chat database, one provider connection and at most one running
/// turn. The UI talks only to this type.
///
/// State machine (see `App::run`, `App::send`, `App::collect`, `App::submit`):
/// - `execute(.open)` must come first; anything else throws `dusk.not_open`.
/// - `execute(.send)` stores the user message and starts a turn: a task running
///   `ChatProvider.complete`. While it runs `Snapshot.generating` is its chat. Requests that
///   need an idle engine throw `dusk.busy`.
/// - The turn reports through `CompletionHandlers`. Each event updates the turn (`partial`,
///   `live`, usage meter, window) and is broadcast as `EngineUpdate.progress`. A tool call
///   suspends the provider in `ask` and shows up as `command` (with `root` and `message`
///   filled) until a matching `submit`/`.toolResult` arrives; a wrong id throws `dusk.stale`.
/// - When the task returns, the answer is stored with `detail` and elapsed time, or the
///   error is kept, and `EngineUpdate.snapshot` is broadcast.
/// - `execute(.stop)` cancels the task, records a pending command as stopped and stores the
///   partial answer with detail "dusk.stopped".
/// - The turn belongs to its chat, not to the selected one: the user may select, create,
///   rename or fork chats while it runs, and the answer is stored where it was asked.
/// - Command budgets and repeat detection are the command gate's decisions (the app's
///   `CommandGate`): the engine reports `Command.step` and keeps a command pending for as
///   long as nobody answers it, so a pause costs nothing here.
/// The API key lives only in memory here and never appears in a snapshot.
public actor Engine {
    /// The subsystems the engine is built from. Tests pass fakes.
    public struct Dependencies: Sendable {
        /// Open (and create or migrate) the database at a path.
        public var openStore: @Sendable (_ path: String) throws -> any ChatStore
        public var provider: any ChatProvider
        public var tokens: any TokenCounter
        public var planner: any ContextPlanner
        public var markdown: any MarkdownParser
        public var differ: any Differ
        /// Character count for the `dusk.stats` detail of a sent message; nil leaves the
        /// detail as the bare model name (Android: plugin failed to load).
        public var textStats: @Sendable (_ text: String) -> Int64?

        public init(openStore: @escaping @Sendable (_ path: String) throws -> any ChatStore,
                    provider: any ChatProvider, tokens: any TokenCounter, planner: any ContextPlanner,
                    markdown: any MarkdownParser, differ: any Differ,
                    textStats: @escaping @Sendable (_ text: String) -> Int64?) {
            self.openStore = openStore
            self.provider = provider
            self.tokens = tokens
            self.planner = planner
            self.markdown = markdown
            self.differ = differ
            self.textStats = textStats
        }

        /// The real subsystems.
        public static var live: Dependencies {
            let tokens = O200kTokenCounter()
            let provider = OpenAIProvider(tokens: tokens, planner: DefaultContextPlanner(tokens: tokens))
            return Dependencies(
                openStore: { try SQLiteStore(path: $0) },
                provider: provider,
                tokens: tokens,
                planner: DefaultContextPlanner(tokens: tokens, tools: { provider.tools(termux: $0) }),
                markdown: DuskMarkdownParser(),
                differ: LineDiffer(),
                textStats: { TextStats.count($0) }
            )
        }
    }

    private let dependencies: Dependencies
    private var store: (any ChatStore)?
    private var subscribers: [UUID: AsyncStream<EngineUpdate>.Continuation] = [:]
    /// A provider is connected in this process.
    private var remote = false
    /// The API key. Memory only.
    private var key = ""
    private var turn: Turn?
    private var serial: UInt64 = 0
    /// Diagnostic of a turn that ended while nobody listened to `updates()`; the next
    /// snapshot carries it.
    private var unreported: String?

    /// Streamed text is announced at most this often; everything else at once.
    private static let textInterval: Duration = .milliseconds(30)

    public init(dependencies: Dependencies = .live) {
        self.dependencies = dependencies
    }

    deinit {
        turn?.flush?.cancel()
        turn?.task.cancel()
        for continuation in subscribers.values { continuation.finish() }
    }

    // MARK: State

    /// Apply a request and return the new state.
    /// `.open` opens the store on first use. `.poll` behaves as `.refresh`. The direct cases
    /// (`.summarize`, `.diff`, `.estimate`, `.markdown`, `.count`, `.models`) are not state
    /// changes: use the typed methods; here they throw `dusk.unavailable`.
    /// A turn error that surfaced since the last snapshot is returned in `Snapshot.error`.
    public func execute(_ request: Request) async throws -> Snapshot {
        // No suspension point below: a request is applied and read back in one piece.
        if case let .open(path, _) = request, store == nil {
            store = try dependencies.openStore(path)
        }
        guard let store else { throw DuskError.notOpen }
        try apply(request, store)
        let snapshot = try snapshot(store, error: unreported)
        unreported = nil
        return snapshot
    }

    /// Answer the pending command and resume the turn (the
    /// incremental path): records the step with the turn's user message, adds the command
    /// and output to `live`, and returns only the new step. Merge it with
    /// `Snapshot.applying(_:)`. Throws `dusk.finished` without a turn, `dusk.stale` when
    /// `result.id` is not the pending command, `dusk.cancelled` when the turn is gone.
    public func submit(_ result: ToolResult) async throws -> Receipt {
        guard let store else { throw DuskError.notOpen }
        return try answer(result, store)
    }

    /// Progress of the running turn and its end, for as long as the caller iterates. Each
    /// call returns an independent stream; a subscriber that joins during a turn first gets
    /// the current progress. Streams finish when the engine is deallocated.
    public nonisolated func updates() -> AsyncStream<EngineUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: EngineUpdate.self)
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id) }
        }
        Task { [weak self] in
            guard let self else { return continuation.finish() }
            await self.subscribe(id, continuation)
        }
        return stream
    }

    /// Streams currently registered (the registration of `updates()` is asynchronous).
    var subscriberCount: Int { subscribers.count }

    private func subscribe(_ id: UUID, _ continuation: AsyncStream<EngineUpdate>.Continuation) {
        subscribers[id] = continuation
        if let turn { continuation.yield(.progress(turn.progress)) }
    }

    private func unsubscribe(_ id: UUID) {
        subscribers[id] = nil
    }

    /// Send an update to every subscriber.
    private func broadcast(_ update: EngineUpdate) {
        for continuation in subscribers.values { continuation.yield(update) }
    }

    // MARK: Queries

    /// Usage of the next request of `chat` if `text` were sent now: `ContextPlanner.plan`
    /// with the trimmed draft's token count.
    public func estimate(chat: Int64, text: String) async throws -> Usage {
        guard let store else { throw DuskError.notOpen }
        let draft = dependencies.tokens.count(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return try plan(store, chat: chat, settings: store.settings(), remote: remote, draft: draft).plan.usage
    }

    /// Ask the provider for handoff notes of the active chat. Throws `dusk.stale` unless
    /// connected, idle, `chat` is active and endpoint and model still match the settings; the
    /// engine stays usable while it runs.
    public func summarize(chat: Int64, endpoint: String, model: String) async throws -> String {
        guard let store else { throw DuskError.notOpen }
        let settings = try store.settings()
        guard remote, turn == nil, try store.active() == chat, settings.endpoint == endpoint,
              settings.remoteModel == model else { throw DuskError.stale }
        let input = try dependencies.planner.summaryInput(settings: settings, history: try store.history(chat))
        let request = CompletionRequest(settings: input.settings, key: key, history: input.history)
        return try await dependencies.provider.summarize(request)
    }

    /// The provider's model catalog. With `key` nil the key in memory is used when
    /// `endpoint` is the configured one, else no key.
    public func models(endpoint: String, key: String?) async throws -> [ModelInfo] {
        guard let store else { throw DuskError.notOpen }
        let saved = try store.settings().endpoint == endpoint ? self.key : ""
        return try await dependencies.provider.models(endpoint: endpoint, key: key ?? saved)
    }

    // MARK: Pure helpers (no engine state, callable from any thread)

    public nonisolated func markdown(_ text: String) -> [MarkdownBlock] {
        dependencies.markdown.parse(text)
    }

    public nonisolated func diff(before: [String: String], after: [String: String], partial: Bool) -> Changes {
        dependencies.differ.compare(before: before, after: after, partial: partial)
    }

    /// Tokens in `text`.
    public nonisolated func count(_ text: String) -> Int {
        dependencies.tokens.count(text)
    }
}

// MARK: - Requests (`App::run`)

extension Engine {
    private func apply(_ request: Request, _ store: any ChatStore) throws {
        let id = try store.active()
        switch request {
        case .open, .refresh, .poll:
            break
        case let .saveProject(chat, project):
            guard chat == id, turn == nil else { throw DuskError.busy }
            try store.saveProject(chat: chat, project: project)
        case let .attach(chat, project):
            guard chat == id, turn == nil else { throw DuskError.busy }
            try store.attach(chat: chat, project: project)
        case let .forgetProject(project):
            guard turn == nil else { throw DuskError.busy }
            try store.forgetProject(project)
        case let .context(chat, policy):
            guard chat == id else { throw DuskError.stale }
            try store.setPolicy(chat: chat, policy: policy)
        case .summarize, .diff, .estimate, .markdown, .count, .models:
            throw DuskError.unavailable
        case let .zoom(percent):
            var settings = try store.settings()
            settings.zoom = percent
            try settings.validate(remote: remote)
            try store.configure(settings)
        case let .catalogLimit(endpoint, model, limit):
            var settings = try store.settings()
            if remote, settings.endpoint == endpoint, settings.remoteModel == model,
               settings.limitSource != "server", limit > 0 {
                settings.autoLimit = limit
                settings.limitSource = "catalog"
                try store.configure(settings)
            }
        case let .toolResult(result):
            _ = try answer(result, store)
        case let .pin(chat, message, pinned):
            guard chat == id else { throw DuskError.stale }
            try store.pin(chat: chat, message: message, pinned: pinned)
        case let .fork(chat, message, title):
            guard chat == id else { throw DuskError.stale }
            try store.fork(chat: chat, through: message, title: title)
        case .new:
            if try !store.history(id).isEmpty { try store.newChat() }
        case let .select(chat):
            try store.select(chat)
        case let .rename(text):
            try store.rename(id, title: text)
        case .delete:
            if let turn, turn.chat == id { abandon(turn) }
            try store.delete(id)
        case let .configure(settings, remote, key):
            try configure(settings, remote: remote, key: key, store)
        case let .send(text):
            try send(chat: id, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                     settings: try store.settings(), store)
        case .stop:
            try stop(store)
        }
    }

    private func configure(_ requested: Settings, remote: Bool, key: String?, _ store: any ChatStore) throws {
        var settings = requested
        let previous = try store.settings()
        let same = settings.endpoint == previous.endpoint && settings.remoteModel == previous.remoteModel
        if same, previous.limitSource == "server" {
            // What the server said about its own window outranks anything typed or guessed.
            settings.autoLimit = previous.autoLimit
            settings.limitSource = previous.limitSource
        } else if !same || settings.autoLimit == 0 {
            settings.autoLimit = dependencies.planner.knownWindow(model: settings.remoteModel) ?? 0
            settings.limitSource = settings.autoLimit > 0 ? "family" : ""
        }
        try settings.validate(remote: remote)
        // A key is never carried over to another server.
        if !remote || settings.endpoint != previous.endpoint { self.key = "" }
        try store.configure(settings)
        self.remote = remote
        if remote, let key { self.key = key }
    }

    private func snapshot(_ store: any ChatStore, error: String?) throws -> Snapshot {
        let active = try store.active()
        let messages = try store.history(active)
        let settings = try store.settings()
        let projects = try store.projects()
        let attached = try store.projectID(chat: active)
        let policy = try store.policy(chat: active)
        var usage = dependencies.planner.plan(
            settings: settings, remote: remote, history: messages,
            project: attached.flatMap { id in projects.first { $0.id == id } }, policy: policy, draft: 0
        ).usage
        let watched = turn.flatMap { $0.chat == active ? $0 : nil }
        usage.live = watched?.live ?? 0
        return Snapshot(
            active: active, projects: projects, policy: policy, chats: try store.list(), messages: messages,
            settings: settings, usage: usage, remote: remote, hasKey: !key.isEmpty, generating: turn?.chat,
            partial: watched?.partial ?? "", elapsed: turn?.elapsed ?? 0, command: turn?.pending?.command,
            error: error
        )
    }

    /// The plan for the next request of `chat` and the project it is attached to.
    private func plan(_ store: any ChatStore, chat: Int64, settings: Settings, remote: Bool,
                      draft: Int) throws -> (plan: ContextPlan, project: Project?) {
        let attached = try store.projectID(chat: chat)
        let project = try attached.flatMap { id in try store.projects().first { $0.id == id } }
        let plan = dependencies.planner.plan(settings: settings, remote: remote, history: try store.history(chat),
                                             project: project, policy: try store.policy(chat: chat), draft: draft)
        return (plan, project)
    }
}

// MARK: - The turn (`App::send`, `App::collect`, `App::submit`)

extension Engine {
    /// `serial` tells a running turn from one that was stopped: whatever a
    /// stopped provider call still reports is dropped.
    private struct Turn {
        let serial: UInt64
        let chat: Int64
        /// The user message of the turn; tool steps are stored with it.
        let message: Int64
        /// Project path, "" without a project.
        let root: String
        let endpoint: String
        let model: String
        /// Detail of the answer to come.
        let detail: String
        let started: ContinuousClock.Instant
        let task: Task<Void, Never>
        var live = 0
        var meter: (input: Int, output: Int)?
        var partial = ""
        var pending: (command: Command, reply: Reply)?
        /// When progress was last announced, and the announcement still owed for text.
        var announced: ContinuousClock.Instant
        var flush: Task<Void, Never>?

        var elapsed: Int64 {
            let passed = (ContinuousClock.now - started).components
            return passed.seconds * 1000 + passed.attoseconds / 1_000_000_000_000_000
        }

        var progress: TurnProgress {
            TurnProgress(chat: chat, live: live, partial: partial, elapsed: elapsed, command: pending?.command)
        }
    }

    private func send(chat: Int64, text: String, settings stored: Settings, _ store: any ChatStore) throws {
        guard turn == nil else { throw DuskError.busy }
        guard !text.isEmpty else { throw DuskError.emptyMessage }
        guard remote else { throw DuskError.noProvider }
        var settings = stored
        var history = try store.history(chat)
        let tokens = dependencies.tokens.count(text)
        let (plan, project) = try plan(store, chat: chat, settings: settings, remote: true, draft: tokens)
        guard settings.autoLimit == 0 || plan.usage.total + plan.usage.reserve <= settings.autoLimit else {
            throw DuskError.contextFull
        }
        history = zip(history, plan.keep).filter(\.1).map(\.0)
        let trimAt = try store.policy(chat: chat).threshold
        settings.prompt = plan.prompt
        if let project { settings.termux = project.termux }
        let model = settings.remoteModel
        let detail = dependencies.textStats(text).map { "dusk.stats:\($0):\(tokens):\(model)" } ?? model
        try store.append(chat: chat, role: "user", content: text, detail: "", elapsed: nil)
        let message = try store.lastMessage(chat)
        history.append(Message(role: "user", content: text))

        serial += 1
        let serial = serial
        let provider = dependencies.provider
        let request = CompletionRequest(settings: settings, key: key, history: history, trimAt: trimAt)
        // The provider's task does not keep the engine alive: without an engine there is
        // nobody to answer, and `deinit` cancels the call.
        let handlers = CompletionHandlers(
            event: { [weak self] event in await self?.receive(event, turn: serial) },
            ask: { [weak self] command in
                guard let reply = try await self?.present(command, turn: serial) else { throw CancellationError() }
                return try await reply.wait()
            }
        )
        let task = Task { [weak self] in
            let result: Result<String, any Error>
            do {
                result = .success(try await provider.complete(request, handlers: handlers))
            } catch {
                result = .failure(error)
            }
            await self?.finish(turn: serial, result)
        }
        let now = ContinuousClock.now
        turn = Turn(serial: serial, chat: chat, message: message, root: project?.path ?? "",
                    endpoint: settings.endpoint, model: model, detail: detail, started: now, task: task,
                    announced: now)
    }

    /// One event of the running completion (`App::collect`).
    private func receive(_ event: CompletionEvent, turn serial: UInt64) {
        guard turn?.serial == serial else { return }
        switch event {
        case let .delta(text):
            turn?.partial += text
            announceText()
        case let .toolWindow(tokens):
            turn?.live = tokens
            announce()
        case let .meter(input, output):
            let sum = turn?.meter ?? (0, 0)
            turn?.meter = (Self.saturating(sum.input, input), Self.saturating(sum.output, output))
        case let .window(limit):
            // The server named its real window: remember it unless the user moved on to
            // another model meanwhile. The turn itself fails with `dusk.window`.
            guard let store, let turn, var settings = try? store.settings(),
                  settings.endpoint == turn.endpoint, settings.remoteModel == turn.model else { return }
            settings.autoLimit = limit
            settings.limitSource = "server"
            try? store.configure(settings)
        }
    }

    /// A tool call: show the command and hand back the place its result will arrive at.
    private func present(_ command: Command, turn serial: UInt64) throws -> Reply {
        guard var turn, turn.serial == serial else { throw DuskError.stopped }
        // The provider asks one command at a time; a second question replaces the first.
        turn.pending?.reply.cancel()
        var command = command
        command.root = turn.root
        command.message = turn.message
        let reply = Reply()
        turn.pending = (command, reply)
        self.turn = turn
        announce()
        return reply
    }

    private func answer(_ result: ToolResult, _ store: any ChatStore) throws -> Receipt {
        guard var turn else { throw DuskError.finished }
        guard let (command, reply) = turn.pending, command.id == result.id else { throw DuskError.stale }
        let action = ActivityStep(
            command: command.text, termux: command.termux, path: command.root,
            output: String(String.UnicodeScalarView(result.output.unicodeScalars.prefix(4096))),
            stopped: false, report: result.report ?? Report()
        )
        try store.record(message: turn.message, activity: action)
        turn.live += dependencies.tokens.count(command.text) + dependencies.tokens.count(result.output)
        turn.pending = nil
        self.turn = turn
        guard reply.fulfil(result.output) else { throw DuskError.cancelled }
        announce()
        return Receipt(chat: turn.chat, message: turn.message, live: turn.live, action: action)
    }

    /// The provider call returned (`Event::Done`), or was cancelled by something other than
    /// the engine (`dusk.interrupted`).
    private func finish(turn serial: UInt64, _ result: Result<String, any Error>) {
        guard let turn, turn.serial == serial, let store else { return }
        release(turn)
        var failure: String?
        do {
            let answer = try result.get()
            let detail = turn.meter.map { "dusk.meter:\($0.input):\($0.output):\(turn.detail)" } ?? turn.detail
            try store.append(chat: turn.chat, role: "assistant", content: answer, detail: detail, elapsed: turn.elapsed)
        } catch is CancellationError {
            failure = DuskError.interrupted.code
        } catch {
            failure = Self.describe(error)
        }
        // Whoever listens is told now; otherwise the next request brings the news.
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: failure) {
            broadcast(.snapshot(snapshot))
        } else if let failure {
            unreported = failure
        }
    }

    private func stop(_ store: any ChatStore) throws {
        guard let turn else { return }
        abandon(turn)
        if let command = turn.pending?.command {
            try store.record(message: turn.message, activity: ActivityStep(
                command: command.text, termux: command.termux, path: command.root, output: "", stopped: true))
        }
        if !turn.partial.isEmpty {
            try store.append(chat: turn.chat, role: "assistant", content: turn.partial,
                             detail: DuskError.stopped.code, elapsed: turn.elapsed)
        }
    }

    /// End the turn without an answer and stop its provider call.
    private func abandon(_ turn: Turn) {
        release(turn)
        turn.task.cancel()
    }

    /// Forget the turn: from here on its serial matches nothing.
    private func release(_ turn: Turn) {
        turn.flush?.cancel()
        turn.pending?.reply.cancel()
        self.turn = nil
    }

    // MARK: Progress

    /// Tell subscribers where the turn stands.
    private func announce() {
        guard let turn else { return }
        turn.flush?.cancel()
        self.turn?.flush = nil
        self.turn?.announced = .now
        broadcast(.progress(turn.progress))
    }

    /// The same for streamed text, which arrives in hundreds of small pieces: each update
    /// carries the whole text, so they are spaced out and the last one is always delivered.
    private func announceText() {
        guard let turn, turn.flush == nil else { return }
        let wait = Self.textInterval - (ContinuousClock.now - turn.announced)
        guard wait > .zero else { return announce() }
        let serial = turn.serial
        self.turn?.flush = Task { [weak self] in
            guard (try? await Task.sleep(for: wait)) != nil else { return }
            await self?.flush(turn: serial)
        }
    }

    private func flush(turn serial: UInt64) {
        guard turn?.serial == serial else { return }
        turn?.flush = nil
        announce()
    }

    // MARK: Helpers

    /// The text of a failed turn: a "dusk." code or what the
    /// provider said.
    private static func describe(_ error: any Error) -> String {
        (error as? DuskError)?.code ?? error.localizedDescription
    }

    private static func saturating(_ a: Int, _ b: Int) -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : sum
    }
}
