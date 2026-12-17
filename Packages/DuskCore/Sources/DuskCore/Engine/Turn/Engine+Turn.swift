// The turn (`App::send`, `App::collect`, `App::submit`).
import Foundation

extension Engine {
    /// `serial` tells a running turn from one that was stopped: whatever a
    /// stopped provider call still reports is dropped.
    struct Turn {
        let serial: UInt64
        let chat: Int64
        /// The message the turn answers: the user's, or the first message from its agents
        /// that started the round after an answer; tool steps are stored with it.
        var message: Int64
        /// Project path, "" without a project.
        let root: String
        /// What the file tools may touch: the project and the chat's folder.
        let scope: FileScope?
        /// The same with the app's container, for Full access; nil when the turn started
        /// without it.
        let fullScope: FileScope?
        /// The chat had Full access when the turn started (`Engine.fullAccess` checks it is
        /// still on).
        let fullAccess: Bool
        /// Settings › Connectors for the web tools.
        let connectors: ConnectorSettings
        /// What the turn is sent with: provider, model, limits, switches and the full
        /// system text.
        let settings: Settings
        /// The app's notes of the system text (folder, date, unattended run), which an
        /// agent asked in this turn gets too.
        let notes: [String]
        let trimAt: Int
        /// Started by a schedule or Shortcuts: nobody is there to approve, so anything that
        /// would wait for the user is refused at once (`ToolGate`, D23).
        let unattended: Bool
        let endpoint: String
        let model: String
        /// Detail of the answer to come.
        let detail: String
        let started: ContinuousClock.Instant
        let task: Task<Void, Never>
        var live = 0
        var meter: (input: Int, output: Int)?
        /// Text of the reply being written: since the last tool call, as a new note or the
        /// answer starts there.
        var partial = ""
        var pending: (command: Command, reply: Reply)?
        /// The native call running now, after it was allowed or at once for a read.
        var running: Command?
        /// The latest bold title of the reasoning streamed since the last call, and the
        /// line of reasoning still being written (`CallDescription.reasoningTitle`).
        var thought: String?
        var reasoning = ""
        /// The checked call of a pending native tool (`pending.command.tool` set).
        var native: ToolCall?
        /// The chat answered and waits for its agents (`awaitAgents`): the answer is stored.
        var awaiting = false
        /// The last answer is stored already: the end of the turn stores no other.
        var answered = false
        /// When progress was last announced, and the announcement still owed for text.
        var announced: ContinuousClock.Instant
        var flush: Task<Void, Never>?

        var elapsed: Int64 {
            let passed = (ContinuousClock.now - started).components
            return passed.seconds * 1000 + passed.attoseconds / 1_000_000_000_000_000
        }

        var progress: TurnProgress {
            TurnProgress(chat: chat, live: live, partial: partial, elapsed: elapsed, command: pending?.command,
                         running: running, thought: thought, spent: spent)
        }

        /// Tokens the turn used, input and output of every call; nil before any call
        /// reported usage.
        var spent: Int? {
            meter.map { Engine.saturating($0.input, $0.output) }
        }
    }

    func send(chat: Int64, text: String, attachments: [Attachment] = [], settings stored: Settings,
              unattended: Bool = false, _ store: any ChatStore) throws {
        guard turn == nil else { throw DuskError.busy }
        guard !text.isEmpty || !attachments.isEmpty else { throw DuskError.emptyMessage }
        let draft = dependencies.tokens.count(text) + attachments.reduce(0) { $0 + $1.cost(full: true) }
        var prepared = try prepare(store, chat: chat, settings: stored, draft: draft, text: text, unattended: unattended)
        try checkSources(attachments, folder: prepared.folder)
        let detail = dependencies.textStats(text).map { "dusk.stats:\($0):\(draft):\(prepared.settings.remoteModel)" }
            ?? prepared.settings.remoteModel
        // What the chat's agents wrote that no turn took comes first: the user writes after it.
        takeAgentMail(chat: chat, store)
        agentMail[chat] = 0
        try store.append(chat: chat, role: "user", content: text, detail: "", elapsed: nil, created: stamp)
        let message = try store.lastMessage(chat)
        if !attachments.isEmpty { try store.addAttachments(message: message, attachments) }
        prepared.history.append(Message(role: "user", content: text, id: message, attachments: attachments))
        begin(prepared, chat: chat, message: message, detail: detail, images: true, unattended: unattended)
    }

    /// Ask again for the last user message of `chat`, which has no answer yet; with `images`
    /// false its pictures (and all others) go as notes.
    func resend(chat: Int64, images: Bool, settings stored: Settings, _ store: any ChatStore) throws {
        guard turn == nil else { throw DuskError.busy }
        var history = try store.history(chat)
        guard let last = history.popLast(), last.role == "user" || last.isMail else { throw DuskError.stale }
        let draft = dependencies.tokens.count(last.content) + last.attachments.reduce(0) { $0 + $1.cost(full: images) }
        var prepared = try prepare(store, chat: chat, settings: stored, draft: draft, text: last.content, without: last.id)
        prepared.history.append(last)
        let detail = dependencies.textStats(last.content).map { "dusk.stats:\($0):\(draft):\(prepared.settings.remoteModel)" }
            ?? prepared.settings.remoteModel
        begin(prepared, chat: chat, message: last.id, detail: detail, images: images, unattended: false)
    }

    /// What a turn starts from: the history it sends, the settings, the key and the folders.
    struct Prepared {
        var history: [Message]
        var settings: Settings
        var key: String
        var project: Project?
        var folder: String?
        var trimAt: Int
        /// The app's notes of the system text, the task board left out.
        var notes: [String] = []
        /// The chat's mode is Full access.
        var fullAccess = false
    }

    /// Check the provider and the window, make the session folder and plan the request;
    /// `without` leaves that message out of the planned history (a resend adds it back).
    private func prepare(_ store: any ChatStore, chat: Int64, settings stored: Settings, draft: Int, text: String,
                         without: Int64? = nil, unattended: Bool = false) throws -> Prepared {
        // Settings reset after a failed integrity check have no endpoint; the next snapshot
        // also disconnects.
        guard remote, !stored.endpoint.isEmpty else { throw DuskError.noProvider }
        var (plan, project, settings) = try plan(store, chat: chat, settings: stored, remote: true, draft: draft, text: text)
        guard settings.autoLimit == 0 || plan.usage.total + plan.usage.reserve <= settings.autoLimit else {
            throw DuskError.contextFull
        }
        // A chat on another saved provider needs that provider's key.
        let key = keys[settings.endpoint] ?? ""
        if settings.endpoint != stored.endpoint, key.isEmpty,
           settings.profiles.first(where: { $0.endpoint == settings.endpoint })?.keyless != true {
            throw DuskError.keyRequired
        }
        let history = zip(try store.history(chat), plan.keep).filter { $0.1 && $0.0.id != without }.map(\.0)
        let trimAt = try store.policy(chat: chat).threshold
        // Made before the message is stored, so a failure leaves nothing half done.
        let folder = try sessionFolder(chat, store)
        let saved = chat > 0 ? folder : nil
        // The user's text (master prompt, mode, snippets, project and chat notes) comes
        // first; the app's notes always follow it (`SystemPrompt`).
        let fullAccess = accessMode(chat: chat, store) == ToolGate.fullAccess
        var notes: [String] = []
        if let saved { notes.append(Self.folderNote(saved, inProject: project != nil)) }
        notes.append(Connectors.timeNote(dependencies.now()))
        if fullAccess { notes.append(Self.fullAccessNote) }
        if unattended { notes.append(fullAccess ? Self.unattendedFullNote : Self.unattendedNote) }
        if !dependencies.tools.offered(settings).isEmpty { notes.append(Self.narrationNote) }
        let shared = notes
        // The board outlives summaries and relaunches: a turn starts by seeing it.
        let board = TaskBoard(try store.tasks(chat: chat))
        if board.hasOpen, dependencies.tools.offered(settings).contains(where: { $0.name == TasksTool.name }) {
            notes.append("Your task board for this chat (the tasks tool):\n" + board.text)
        }
        settings.prompt = SystemPrompt.compose(user: plan.prompt, notes: notes)
        return Prepared(history: history, settings: settings, key: key, project: project, folder: folder, trimAt: trimAt,
                        notes: shared, fullAccess: fullAccess)
    }

    /// Start the provider call for `message` of `chat`.
    private func begin(_ prepared: Prepared, chat: Int64, message: Int64, detail: String, images: Bool, unattended: Bool) {
        serial += 1
        let serial = serial
        let provider = dependencies.provider
        let mode = prepared.fullAccess ? ToolGate.fullAccess : ""
        var request = CompletionRequest(settings: prepared.settings, key: prepared.key, history: prepared.history,
                                        trimAt: prepared.trimAt,
                                        tools: dependencies.tools.specs(prepared.settings, unattended: unattended, mode: mode))
        if let sources { request.enclosures = sources.enclosures(prepared.history, images: images) }
        // The provider's task does not keep the engine alive: without an engine there is
        // nobody to answer, and `deinit` cancels the call.
        let handlers = CompletionHandlers(
            event: { [weak self] event in await self?.receive(event, turn: serial) },
            ask: { [weak self] command in
                // The engine is held only while it routes or runs a call, never while the
                // call waits for the app or the user.
                await self?.beginCall(command, turn: serial)
                guard let route = try await self?.route(command, turn: serial) else { throw CancellationError() }
                switch route {
                case let .done(output):
                    return output
                case let .waiting(reply, id, native):
                    let answer = try await reply.wait()
                    guard native else { return answer }
                    guard let output = try await self?.resume(id, answer: answer, turn: serial) else { throw CancellationError() }
                    return output
                }
            },
            inbox: { [weak self] in
                guard let self else { return [] }
                return await self.inbox(turn: serial) + self.agentInbox(turn: serial)
            }
        )
        let tools = dependencies.tools
        let services = dependencies.services
        let settings = prepared.settings
        let task = Task { [weak self, request] in
            var request = request
            // MCP servers not listed since launch are listed now, so their tools are offered.
            // An unattended run outside Full access offers none of them (they are `.network`),
            // so it lists nothing.
            if !unattended || !mode.isEmpty { await tools.prepare(settings, services: services) }
            request.tools = tools.specs(settings, unattended: unattended, mode: mode)
            let result: Result<String, any Error>
            do {
                var answer = try await provider.complete(request, handlers: handlers)
                // The chat answered while its agents work: their messages start the next round.
                while let history = await self?.awaitAgents(turn: serial, answer: answer) {
                    request.history = history
                    if let enclosures = await self?.enclosures(history, images: images) { request.enclosures = enclosures }
                    answer = try await provider.complete(request, handlers: handlers)
                }
                result = .success(answer)
            } catch {
                result = .failure(error)
            }
            await self?.finish(turn: serial, result)
        }
        let now = ContinuousClock.now
        let saved = chat > 0 ? prepared.folder : nil
        let scope = dependencies.folders.flatMap {
            FileScope(workspace: $0.workspace, project: prepared.project?.path, folder: prepared.folder)
        }
        let fullScope = prepared.fullAccess ? dependencies.folders.flatMap { folders in
            folders.sandbox.flatMap {
                FileScope(workspace: folders.workspace, project: prepared.project?.path, folder: prepared.folder, sandbox: $0)
            }
        } : nil
        turn = Turn(serial: serial, chat: chat, message: message, root: prepared.project?.path ?? saved ?? "", scope: scope,
                    fullScope: fullScope, fullAccess: prepared.fullAccess,
                    connectors: prepared.settings.connectors, settings: prepared.settings, notes: prepared.notes,
                    trimAt: prepared.trimAt, unattended: unattended,
                    endpoint: prepared.settings.endpoint, model: prepared.settings.remoteModel, detail: detail,
                    started: now, task: task, announced: now)
        // Agents of this chat that wait for its turn start now.
        wakeWaiting()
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

    /// The system prompt's line for a run nobody watches.
    static let unattendedNote = "This run was started by a schedule or a shortcut and nobody is watching it. "
        + "Tools that change files, use the network or run commands are not available; read what you need and "
        + "write the result as your answer."

    /// The system prompt's line on writing while tools run (the original's ROOT.md): the
    /// transcript shows each line as a note and each description as the live status.
    static let narrationNote = "While you work, write at most one line before a group of tool calls. "
        + "Give every tool call that takes a `description` one: what it does, in 5-10 words, present tense; "
        + "the user watches it while the call runs."

    /// The system prompt's line about a saved chat's folder.
    static func folderNote(_ folder: String, inProject: Bool) -> String {
        "This chat's folder is \(folder) in the workspace. Save the files you download or make for this "
            + "chat there; files the user attaches are in its \(ChatFolders.sources)/ folder. "
            + (inProject ? "Commands start in the project folder." : "Commands start in the chat's folder.")
    }

    /// One event of the running completion (`App::collect`).
    func receive(_ event: CompletionEvent, turn serial: UInt64) {
        guard turn?.serial == serial else { return }
        switch event {
        case let .delta(text):
            turn?.partial += text
            announceText()
        case let .reasoning(text):
            think(text)
        case let .toolWindow(tokens):
            turn?.live = tokens
            announce()
        case let .meter(input, output):
            let sum = turn?.meter ?? (0, 0)
            turn?.meter = (Self.saturating(sum.input, input), Self.saturating(sum.output, output))
            announce()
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

    /// The provider asks for a call. The first call of a reply ends the text being written:
    /// that text now goes with the call as its note, and the next reply starts afresh. Not
    /// announced: the call itself is, a moment later, so the note never leaves the screen.
    func beginCall(_ command: Command, turn serial: UInt64) {
        guard var turn, turn.serial == serial, command.position == 1 else { return }
        turn.flush?.cancel()
        turn.flush = nil
        turn.partial = ""
        turn.thought = nil
        turn.reasoning = ""
        self.turn = turn
    }

    /// Reasoning streamed beside the reply: its latest bold title is what the turn is
    /// thinking about. Only the line being written is kept.
    private func think(_ piece: String) {
        guard var turn else { return }
        let lines = (turn.reasoning + piece).split(separator: "\n", omittingEmptySubsequences: false)
        var thought = turn.thought
        for line in lines {
            if let title = CallDescription.reasoningTitle(String(line)) { thought = title }
        }
        turn.reasoning = String((lines.last ?? "").suffix(512))
        let changed = thought != turn.thought
        turn.thought = thought
        self.turn = turn
        if changed { announce() }
    }

    /// A tool call: show the command and hand back the place its result will arrive at.
    /// `native` is the checked call of a native tool that waits for the user.
    func present(_ command: Command, native: ToolCall? = nil, turn serial: UInt64) throws -> Reply {
        guard var turn, turn.serial == serial else { throw DuskError.stopped }
        // The provider asks one command at a time; a second question replaces the first.
        turn.pending?.reply.cancel()
        var command = command
        command.root = turn.root
        command.message = turn.message
        command.unattended = turn.unattended
        // Read now, not at the start of the turn: a mode changed meanwhile applies. A policy
        // that cannot be read asks.
        if let store {
            do {
                command.access = try store.policy(chat: turn.chat).access
            } catch {
                command.access = "ask"
            }
        }
        let reply = Reply()
        turn.pending = (command, reply)
        turn.native = native
        self.turn = turn
        announce()
        return reply
    }

    func answer(_ result: ToolResult, _ store: any ChatStore) throws -> Receipt {
        guard var turn else { throw DuskError.finished }
        guard let (command, reply) = turn.pending, command.id == result.id else { throw DuskError.stale }
        let output = result.output
        let action = ActivityStep(command, output: output, report: result.report ?? Report())
        try store.record(message: turn.message, activity: action)
        if command.agent == nil { turn.live += dependencies.tokens.count(command.text) + dependencies.tokens.count(output) }
        turn.pending = nil
        turn.native = nil
        self.turn = turn
        pendingFreed()
        guard reply.fulfil(output) else { throw DuskError.cancelled }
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
            if !turn.answered {
                try store.append(chat: turn.chat, role: "assistant", content: answer, detail: answerDetail(turn),
                                 elapsed: turn.elapsed, created: stamp)
            }
        } catch is CancellationError {
            failure = DuskError.interrupted.code
        } catch {
            failure = Self.describe(error)
        }
        if let failure {
            reportTurn(failure, model: turn.model, endpoint: turn.endpoint)
            // Nothing is left to read what its agents would write.
            stopAgents(chat: turn.chat)
        }
        // Whoever listens is told now; otherwise the next request brings the news.
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: failure) {
            broadcast(.snapshot(snapshot))
        } else if let failure {
            unreported = failure
        }
        // Jobs that finished after the turn's last round start the next one.
        if !dependencies.jobs.waiting.isEmpty { jobsChanged() }
        if !dependencies.agents.wakingChats.isEmpty { deliverAgentMail() }
    }

    /// Stop the running turn. A stop the user asked for (`agents`) also stops every agent
    /// below the chat, so none reports back and starts it again; a message sent at once
    /// (`sendNow`) only takes the turn's place, as the original's `send_now`.
    func stop(_ store: any ChatStore, agents: Bool = true) throws {
        guard let turn else { return }
        abandon(turn)
        if agents { stopAgents(chat: turn.chat) }
        if let command = turn.pending?.command {
            try store.record(message: turn.message, activity: ActivityStep(command, output: "", stopped: true))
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
        approved.removeAll()
        pendingFreed()
        agentsMoved()
    }

    /// What a stored answer of `turn` carries for the screen: the turn's usage and model.
    func answerDetail(_ turn: Turn) -> String {
        turn.meter.map { "dusk.meter:\($0.input):\($0.output):\(turn.detail)" } ?? turn.detail
    }

    // MARK: Helpers

    /// The text of a failed turn: a "dusk." code or what the
    /// provider said.
    private static func describe(_ error: any Error) -> String {
        (error as? DuskError)?.code ?? error.localizedDescription
    }

    static func saturating(_ a: Int, _ b: Int) -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : sum
    }
}
