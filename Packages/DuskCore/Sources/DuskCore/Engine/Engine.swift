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
/// - A native tool call (`Engine+Tools.swift`) is checked against its schema; a read-class
///   tool runs at once, any other waits as `command` until `.approveTool` (then it runs) or
///   a `.toolResult` (the user declined). Each leaves an `ActivityStep` with the tool.
/// - When the task returns, the answer is stored with `detail` and elapsed time, or the
///   error is kept, and `EngineUpdate.snapshot` is broadcast.
/// - `execute(.stop)` cancels the task, records a pending command as stopped and stores the
///   partial answer with detail "dusk.stopped".
/// - The turn belongs to its chat, not to the selected one: the user may select, create,
///   rename or fork chats while it runs, and the answer is stored where it was asked.
/// - Temporary chats (negative ids, `Request.start(temporary: true)`) live in memory only;
///   `ChatRouter` keeps them apart from the database. Their files go to a temporary folder
///   that the first `.open` of a process sweeps.
/// - Command budgets and repeat detection are the command gate's decisions (the app's
///   `CommandGate`): the engine reports `Command.step` and keeps a command pending for as
///   long as nobody answers it, so a pause costs nothing here.
/// The API key lives only in memory here and never appears in a snapshot.
///
/// Records the store reports as changed outside the app (`ChatStore.takeTampering()`) are
/// announced once as `dusk.tampered` in `Snapshot.error`. Reset settings have no endpoint,
/// so the engine also disconnects and forgets the key.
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
        /// The current time, for the times stored with messages and chats.
        public var now: @Sendable () -> Date
        /// The device's calendar and time zone, for the timetable of scheduled tasks.
        public var calendar: Calendar
        /// Where chats keep their files; nil makes none (tests).
        public var folders: ChatFolders?
        /// Saved snippets and modes; nil has only the built-in modes.
        public var prompts: PromptLibrary?
        /// Skills and agents, built-in and the user's; nil has none (and no `load_skill`).
        public var catalog: CatalogLibrary?
        /// The instructions file of a project (AGENTS.md, else CLAUDE.md) as the app read
        /// it without following links; nil when there is none. The engine caps and labels it.
        public var instructions: @Sendable (_ project: Project) -> (file: String, text: String)?
        /// Where errors and failed turns are reported (the app's `LogStore`); nil reports
        /// nothing.
        public var incidents: (any IncidentSink)?
        /// The tools a turn may offer (`ToolCatalog.standard`; tests pass fakes).
        public var tools: ToolCatalog
        /// What the app lends the tools (Keychain, the open_url prompt).
        public var services: ToolServices
        /// The MCP servers' sessions and tool lists; `tools` offers its tools.
        public var mcp: MCPHub
        /// The background jobs of the chats; the app runs their commands.
        public var jobs: JobBook
        /// The chats' subagents; the engine runs them (`Engine+Agents.swift`).
        public var agents: AgentBook

        public init(openStore: @escaping @Sendable (_ path: String) throws -> any ChatStore,
                    provider: any ChatProvider, tokens: any TokenCounter, planner: any ContextPlanner,
                    markdown: any MarkdownParser, differ: any Differ,
                    textStats: @escaping @Sendable (_ text: String) -> Int64?,
                    now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .autoupdatingCurrent,
                    folders: ChatFolders? = nil,
                    prompts: PromptLibrary? = nil, catalog: CatalogLibrary? = nil,
                    instructions: @escaping @Sendable (_ project: Project) -> (file: String, text: String)? = { _ in nil },
                    incidents: (any IncidentSink)? = nil, tools: ToolCatalog = .standard,
                    services: ToolServices = .none, mcp: MCPHub = MCPHub(), jobs: JobBook = JobBook(),
                    agents: AgentBook = AgentBook()) {
            self.openStore = openStore
            self.provider = provider
            self.tokens = tokens
            self.planner = planner
            self.markdown = markdown
            self.differ = differ
            self.textStats = textStats
            self.now = now
            self.calendar = calendar
            self.folders = folders
            self.prompts = prompts
            self.catalog = catalog
            self.instructions = instructions
            self.incidents = incidents
            self.tools = (catalog.map { tools.with(library: $0) } ?? tools).with(source: mcp)
            self.services = services
            self.mcp = mcp
            self.jobs = jobs
            self.agents = agents
        }

        /// The real subsystems. `sealer` is asked for the database key each time the store
        /// opens; the app reads it from the Keychain.
        public static func live(sealer: @escaping @Sendable () throws -> Sealer, prompts: PromptLibrary? = nil,
                                catalog library: CatalogLibrary? = nil,
                                instructions: @escaping @Sendable (_ project: Project) -> (file: String, text: String)? = { _ in nil },
                                folders: ChatFolders? = nil, incidents: (any IncidentSink)? = nil,
                                tools: ToolCatalog = .standard, services: ToolServices = .none,
                                jobs: JobBook = JobBook(), agents: AgentBook = AgentBook()) -> Dependencies {
            let tokens = O200kTokenCounter()
            let mcp = MCPHub()
            let catalog = (library.map { tools.with(library: $0) } ?? tools).with(source: mcp)
            let provider = RoutingProvider(fallback: OpenAIProvider(tokens: tokens, planner: DefaultContextPlanner(tokens: tokens)))
            return Dependencies(
                openStore: { try SQLiteStore(path: $0, sealer: sealer()) },
                provider: provider,
                tokens: tokens,
                planner: DefaultContextPlanner(tokens: tokens, tools: { catalog.json($0, origin: .builtIn) },
                                               mcp: { catalog.json($0, origin: .source) }),
                markdown: DuskMarkdownParser(),
                differ: LineDiffer(),
                textStats: { TextStats.count($0) },
                folders: folders,
                prompts: prompts,
                catalog: library,
                instructions: instructions,
                incidents: incidents,
                tools: catalog,
                services: services,
                mcp: mcp,
                jobs: jobs,
                agents: agents
            )
        }
    }

    let dependencies: Dependencies
    var store: ChatRouter?
    var subscribers: [UUID: AsyncStream<EngineUpdate>.Continuation] = [:]
    /// A provider is connected in this process.
    var remote = false
    /// API keys by endpoint. Memory only; a key is only ever sent to its own endpoint.
    var keys: [String: String] = [:]
    var turn: Turn?
    var serial: UInt64 = 0
    /// Diagnostic of a turn that ended while nobody listened to `updates()`; the next
    /// snapshot carries it.
    var unreported: String?
    /// Files each chat read through `read_file` (edits need one).
    let reads = ReadLedger()
    /// Native tool calls the user allowed, waiting for their run (`approve`).
    var approved: [Int64: Allowed] = [:]
    /// Scheduled tasks that came due while the app was away, until the user dismisses them.
    var away: [AwayRun] = []
    /// The provider loops of the agents at work, by agent id (`Engine+AgentRun.swift`).
    var agentTasks: [String: Task<Void, Never>] = [:]
    /// What each agent at work can call, by agent id.
    var agentTools: [String: Set<String>] = [:]
    /// What each agent wrote since its last call: what a stop reports it had so far.
    var agentText: [String: String] = [:]
    /// Messages from agents each chat took since the user last wrote (`AgentBook.maxMessagesPerTurn`).
    var agentMail: [Int64: Int] = [:]
    /// The turn waiting for its agents, resumed whenever an agent changes (`awaitAgents`).
    var agentWaits: [CheckedContinuation<Void, Never>] = []
    /// Calls waiting for the turn's one place for a command (`waitForPending`).
    var pendingWaits: [CheckedContinuation<Void, Never>] = []
    /// A snapshot for the agents' news is on its way (`broadcastState`).
    var stateQueued = false

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    deinit {
        turn?.flush?.cancel()
        turn?.task.cancel()
        for task in agentTasks.values { task.cancel() }
        for continuation in subscribers.values { continuation.finish() }
    }

    /// Now in Unix milliseconds, as stored in `created` and `updated`.
    var stamp: Int64 { Int64((dependencies.now().timeIntervalSince1970 * 1000).rounded()) }

    // MARK: State

    /// Apply a request and return the new state.
    /// `.open` opens the store on first use. `.poll` behaves as `.refresh`. The direct cases
    /// (`.summarize`, `.diff`, `.estimate`, `.markdown`, `.count`, `.models`) are not state
    /// changes: use the typed methods; here they throw `dusk.unavailable`.
    /// A turn error that surfaced since the last snapshot is returned in `Snapshot.error`.
    public func execute(_ request: Request) async throws -> Snapshot {
        // No suspension point below: a request is applied and read back in one piece.
        do {
            if case let .open(path, _) = request, store == nil {
                store = ChatRouter(saved: try dependencies.openStore(path))
                dependencies.folders?.sweepTemporary()
                dependencies.jobs.observe { [weak self] in Task { await self?.jobsChanged() } }
                dependencies.agents.observe { [weak self] in Task { await self?.agentsChanged() } }
            }
            guard let store else { throw DuskError.notOpen }
            try apply(request, store)
            // Messages of finished jobs wait for an idle engine with a provider: this request
            // may have made one (a stop, a key). The screen gets this request's state first.
            if turn == nil, remote, !dependencies.jobs.waiting.isEmpty { Task { self.jobsChanged() } }
            let snapshot = try snapshot(store, error: unreported)
            unreported = nil
            return snapshot
        } catch {
            report(error, request: Self.name(of: request))
            throw error
        }
    }

    /// Answer the pending command and resume the turn (the
    /// incremental path): records the step with the turn's user message, adds the command
    /// and output to `live`, and returns only the new step. Merge it with
    /// `Snapshot.applying(_:)`. Throws `dusk.finished` without a turn, `dusk.stale` when
    /// `result.id` is not the pending command, `dusk.cancelled` when the turn is gone.
    public func submit(_ result: ToolResult) async throws -> Receipt {
        do {
            guard let store else { throw DuskError.notOpen }
            return try answer(result, store)
        } catch {
            report(error, request: "submit")
            throw error
        }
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
    func broadcast(_ update: EngineUpdate) {
        for continuation in subscribers.values { continuation.yield(update) }
    }

    // MARK: Queries

    /// Usage of the next request of `chat` if `text` were sent now: `ContextPlanner.plan`
    /// with the trimmed draft's token count, plus what its `attachments` cost.
    public func estimate(chat: Int64, text: String, attachments: [Attachment] = []) async throws -> Usage {
        guard let store else { throw DuskError.notOpen }
        let draft = dependencies.tokens.count(text.trimmingCharacters(in: .whitespacesAndNewlines))
            + attachments.reduce(0) { $0 + $1.cost(full: true) }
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
        let request = CompletionRequest(settings: input.settings, key: keys[settings.endpoint] ?? "", history: input.history)
        return try await dependencies.provider.summarize(request)
    }

    /// The provider's model catalog. With `key` nil the key in memory for `endpoint` is
    /// used, else no key.
    public func models(endpoint: String, key: String?, proxies: [String]? = nil) async throws -> [ModelInfo] {
        guard let store else { throw DuskError.notOpen }
        do {
            let settings = try store.settings()
            let pool = proxies ?? settings.proxyPool(for: endpoint)
            let keyless = settings.activeProfile?.endpoint == endpoint && settings.activeProfile?.keyless == true
            let credential = key ?? (keyless ? "" : keys[endpoint] ?? "")
            return try await dependencies.provider.models(endpoint: endpoint, key: credential, proxies: pool)
        } catch {
            reportUnreachable(error, endpoint: endpoint, request: "models")
            throw error
        }
    }

    // MARK: Prompts

    /// Built-in modes and the saved snippets and modes.
    public func prompts() -> PromptCatalog {
        dependencies.prompts?.catalog() ?? PromptCatalog()
    }

    /// Save a snippet or mode. `dusk.invalid_prompt` for a bad name or text, or without a
    /// library.
    public func savePrompt(_ prompt: Prompt) throws {
        guard let library = dependencies.prompts else { throw DuskError.invalidPrompt }
        try library.save(prompt)
    }

    public func deletePrompt(_ kind: Prompt.Kind, name: String) throws {
        guard let library = dependencies.prompts else { throw DuskError.invalidPrompt }
        try library.delete(kind, name: name)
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
