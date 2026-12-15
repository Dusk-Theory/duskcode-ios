// The turn (`App::send`, `App::collect`, `App::submit`).
import Foundation

extension Engine {
    /// `serial` tells a running turn from one that was stopped: whatever a
    /// stopped provider call still reports is dropped.
    struct Turn {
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

    func send(chat: Int64, text: String, settings stored: Settings, _ store: any ChatStore) throws {
        guard turn == nil else { throw DuskError.busy }
        guard !text.isEmpty else { throw DuskError.emptyMessage }
        // Settings reset after a failed integrity check have no endpoint; the next snapshot
        // also disconnects.
        guard remote, !stored.endpoint.isEmpty else { throw DuskError.noProvider }
        var history = try store.history(chat)
        let tokens = dependencies.tokens.count(text)
        var (plan, project, settings) = try plan(store, chat: chat, settings: stored, remote: true, draft: tokens, text: text)
        guard settings.autoLimit == 0 || plan.usage.total + plan.usage.reserve <= settings.autoLimit else {
            throw DuskError.contextFull
        }
        // A chat on another saved provider needs that provider's key.
        let key = keys[settings.endpoint] ?? ""
        if settings.endpoint != stored.endpoint, key.isEmpty,
           settings.profiles.first(where: { $0.endpoint == settings.endpoint })?.keyless != true {
            throw DuskError.keyRequired
        }
        history = zip(history, plan.keep).filter(\.1).map(\.0)
        let trimAt = try store.policy(chat: chat).threshold
        // Made before the message is stored, so a failure leaves nothing half done.
        let folder = try sessionFolder(chat, store)
        let saved = chat > 0 ? folder : nil
        var prompt = [plan.prompt]
        if let saved { prompt.append(Self.folderNote(saved, inProject: project != nil)) }
        settings.prompt = prompt.filter { !$0.isEmpty }.joined(separator: "\n\n")
        if let project { settings.termux = project.termux }
        let model = settings.remoteModel
        let detail = dependencies.textStats(text).map { "dusk.stats:\($0):\(tokens):\(model)" } ?? model
        try store.append(chat: chat, role: "user", content: text, detail: "", elapsed: nil, created: stamp)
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
        turn = Turn(serial: serial, chat: chat, message: message, root: project?.path ?? saved ?? "",
                    endpoint: settings.endpoint, model: model, detail: detail, started: now, task: task,
                    announced: now)
    }

    /// The chat's session folder, made at its first send; nil for a chat without one.
    func sessionFolder(_ chat: Int64, _ store: any ChatStore) throws -> String? {
        guard let folders = dependencies.folders else { return nil }
        switch try store.folder(chat: chat) {
        case .none:
            return nil
        case let .ready(folder):
            if chat > 0 { try folders.restore(folder) }
            return folder
        case .pending:
            let folder = chat < 0 ? try folders.createTemporary() : try folders.create(on: dependencies.now())
            try store.setFolder(chat: chat, folder: folder)
            return folder
        }
    }

    /// The system prompt's line about a saved chat's folder.
    static func folderNote(_ folder: String, inProject: Bool) -> String {
        "This chat's folder is \(folder) in the workspace. Save the files you download or make for this "
            + "chat there; files the user attaches are in its \(ChatFolders.sources)/ folder. "
            + (inProject ? "Commands start in the project folder." : "Commands start in the chat's folder.")
    }

    /// One event of the running completion (`App::collect`).
    private func receive(_ event: CompletionEvent, turn serial: UInt64) {
        guard turn?.serial == serial else { return }
        switch event {
        case let .delta(text):
            turn?.partial += text
            announceText()
        case .reasoning:
            // Not shown yet: the transcript has no place for it (a hook for the UI).
            break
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
        // Read now, not at the start of the turn: a mode changed meanwhile applies.
        if let store, let policy = try? store.policy(chat: turn.chat) { command.access = policy.access }
        let reply = Reply()
        turn.pending = (command, reply)
        self.turn = turn
        announce()
        return reply
    }

    func answer(_ result: ToolResult, _ store: any ChatStore) throws -> Receipt {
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
            try store.append(chat: turn.chat, role: "assistant", content: answer, detail: detail, elapsed: turn.elapsed,
                             created: stamp)
        } catch is CancellationError {
            failure = DuskError.interrupted.code
        } catch {
            failure = Self.describe(error)
        }
        if let failure { reportTurn(failure, model: turn.model) }
        // Whoever listens is told now; otherwise the next request brings the news.
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: failure) {
            broadcast(.snapshot(snapshot))
        } else if let failure {
            unreported = failure
        }
    }

    func stop(_ store: any ChatStore) throws {
        guard let turn else { return }
        abandon(turn)
        if let command = turn.pending?.command {
            try store.record(message: turn.message, activity: ActivityStep(
                command: command.text, termux: command.termux, path: command.root, output: "", stopped: true))
        }
        if !turn.partial.isEmpty {
            try store.append(chat: turn.chat, role: "assistant", content: turn.partial,
                             detail: DuskError.stopped.code, elapsed: turn.elapsed, created: stamp)
        }
    }

    /// End the turn without an answer and stop its provider call.
    func abandon(_ turn: Turn) {
        release(turn)
        turn.task.cancel()
    }

    /// Forget the turn: from here on its serial matches nothing.
    private func release(_ turn: Turn) {
        turn.flush?.cancel()
        turn.pending?.reply.cancel()
        self.turn = nil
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
