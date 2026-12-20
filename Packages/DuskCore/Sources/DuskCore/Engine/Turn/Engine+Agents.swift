// Subagents and the turns, as the original's launcher mail (runtime/agent/messages/mail.rs):
// `ask_agent` opens an agent, or writes to one asked before, and returns at once; the agent
// works in the background (`Engine+AgentRun.swift`) and its messages wait in the book
// (`AgentBook`) for their reader. The chat reads them between its steps (`agentInbox`); once
// it answered, its turn waits for them while any of its agents works, and each that arrives
// starts the next round (`awaitAgents`), at most `AgentBook.maxMessagesPerTurn` between two
// of the user's messages. An agent reads its messages between its steps too, and one that
// answered starts again for a new one while a slot is free (`Settings.maxAgentsAtWork`).
// Stopping a thread stops every agent below it.
//
// One turn runs at a time in the app; an agent's calls that need the app or the user (the
// terminal, a write in Manual approve) wait as its chat's turn's command, one after another
// (`waitForPending`).
import Foundation

extension Engine {
    /// What `ask_agent` uses for `asker` (nil for the chat) of `chat`.
    func agentRunner(chat: Int64, asker: String?) -> AgentRunner {
        AgentRunner { [weak self] ask in
            guard let self else { throw CancellationError() }
            return try await self.askAgent(ask, chat: chat, asker: asker)
        }
    }

    /// Hand `ask` to a new agent, or to the one it names, and say what the asker reads.
    func askAgent(_ ask: AgentAsk, chat: Int64, asker: String?) throws -> String {
        guard let current = turn, current.chat == chat else { throw CancellationError() }
        guard let library = dependencies.catalog else { throw ToolFailure("agents are not available here") }
        let book = dependencies.agents
        let settings = current.settings
        if let effort = ask.effort, !AskAgentTool.efforts.contains(effort) { throw ToolFailure("unknown effort \(effort)") }
        let record: AgentRecord
        if let key = ask.thread {
            guard let found = book.asked(by: asker, chat: chat, key: key) else {
                throw ToolFailure("no agent \(key.prefix(64)) was asked from here or its name is ambiguous; use the exact thread ID")
            }
            if let asked = ask.agent, asked != found.agent { throw ToolFailure("\(key) works as \(found.agent), not \(asked)") }
            book.update(found.id, save: true) { record in
                record.task = ask.task
                if let effort = ask.effort { record.effort = effort }
            }
            deliver(AgentMail(to: .agent(found.id), chat: chat, from: asker, content: letter(ask.task, from: asker, chat: chat),
                              wakes: true))
            record = book.record(found.id) ?? found
        } else {
            let name = ask.agent ?? AgentBrief.general
            let depth = (asker.flatMap(book.record)?.depth ?? 0) + 1
            guard depth <= AgentBook.maxDepth, reachable(asker, library, settings).contains(where: { $0.name == name }) else {
                throw ToolFailure("no agent \(name.prefix(64)) to ask from here")
            }
            if let refusal = book.refusal(chat: chat, asker: asker, limit: settings.maxAgentsAtWork) {
                throw ToolFailure(refusal)
            }
            record = AgentRecord(id: UUID().uuidString.lowercased(), chat: chat, parent: asker, agent: name, depth: depth,
                                 task: ask.task, started: stamp, effort: ask.effort)
            book.open(record, first: letter(ask.task, from: asker, chat: chat))
            launchAgent(record.id)
        }
        let model = settings.remoteModel.isEmpty ? "no model" : settings.remoteModel
        let effort = record.effort ?? (settings.sendEffort ? settings.effort : "the provider's default")
        return "\(record.name) (agent \(record.agent), thread \(record.id), model \(model), effort \(effort)) works on it in "
            + "the background. Call it \(record.name) when you talk about it. What it writes and its final answer will come "
            + "to you as messages from \(record.name); to send it more, use thread \(record.id)."
    }

    /// The agents `asker` may ask: the chat's entries, or those the agent links to.
    func reachable(_ asker: String?, _ library: CatalogLibrary, _ settings: Settings) -> [CatalogNode] {
        guard let asker else { return AskAgentTool.reachable(library, settings.catalog) }
        guard let record = dependencies.agents.record(asker),
              let node = library.enabled(.agent, settings.catalog).first(where: { $0.name == record.agent }) else { return [] }
        return AskAgentTool.reachable(library, settings.catalog, asker: node)
    }

    /// A message for an agent from the thread that asked it.
    func letter(_ text: String, from asker: String?, chat: Int64) -> String {
        let header = asker.flatMap(dependencies.agents.record).map { AgentLetter.header(name: $0.name, id: $0.id) }
            ?? AgentLetter.fromChat(chat)
        return AgentLetter.compose(header: header, text)
    }

    // MARK: Delivery

    /// Store a message for its reader and make sure it reads it: an agent at work at its
    /// next step, one that answered is started again while a slot is free; the chat at its
    /// next step or when its turn waits for its agents.
    func deliver(_ mail: AgentMail) {
        dependencies.agents.post(mail)
        if case let .agent(id) = mail.to, mail.wakes { wake(id) }
    }

    /// Start agent `id` again for what waits for it, if a slot is free and its chat's turn
    /// runs; otherwise it waits.
    func wake(_ id: String) {
        let book = dependencies.agents
        guard let record = book.record(id), !record.working, agentTasks[id] == nil, book.hasMail(.agent(id)) else { return }
        guard turn?.chat == record.chat, book.working < (turn?.settings.maxAgentsAtWork ?? 0) else {
            if record.status != .waiting { book.update(id, save: true) { $0.status = .waiting } }
            return
        }
        launchAgent(id)
    }

    /// Agents of the running chat that wait for a slot start, in the order they came.
    func wakeWaiting() {
        guard let chat = turn?.chat else { return }
        for record in dependencies.agents.agents(chat: chat) where record.status == .waiting {
            wake(record.id)
        }
    }

    /// Store what waits for `chat` as the chat's messages, at most `limit`; answers their words.
    @discardableResult
    func takeAgentMail(chat: Int64, _ store: any ChatStore, limit: Int = .max) -> [String] {
        let taken = dependencies.agents.take(.chat(chat), limit: limit).map(\.content)
        for content in taken {
            try? store.append(chat: chat, role: Message.agent, content: content, detail: "", elapsed: nil, created: stamp)
        }
        return taken
    }

    /// How many more messages from its agents the chat takes before the user writes again.
    func agentRoom(_ chat: Int64) -> Int {
        max(AgentBook.maxMessagesPerTurn - agentMail[chat, default: 0], 0)
    }

    /// A round of the chat's turn ended: what its agents wrote joins the turn there.
    func agentInbox(turn serial: UInt64) -> [String] {
        guard var current = turn, current.serial == serial, let store else { return [] }
        let taken = takeAgentMail(chat: current.chat, store, limit: agentRoom(current.chat))
        guard !taken.isEmpty else { return [] }
        agentMail[current.chat, default: 0] += taken.count
        for content in taken { current.live += dependencies.tokens.count(content) }
        turn = current
        broadcastState()
        return taken
    }

    /// The chat answered `answer`: while its agents work, store the answer, wait for their
    /// messages and return the history the next round sends. Nil ends the turn.
    func awaitAgents(turn serial: UInt64, answer: String) async -> [Message]? {
        guard var current = turn, current.serial == serial, let store else { return nil }
        let chat = current.chat, book = dependencies.agents
        func news() -> Bool { book.hasMail(.chat(chat)) && agentRoom(chat) > 0 }
        guard book.busy(chat: chat) || news() else { return nil }
        if !current.answered {
            try? store.append(chat: chat, role: "assistant", content: answer, detail: answerDetail(current),
                              elapsed: current.elapsed, created: stamp)
        }
        current.answered = true
        current.awaiting = true
        current.partial = ""
        current.thought = nil
        current.reasoning = ""
        turn = current
        broadcastState()
        while !news() {
            guard book.busy(chat: chat), !Task.isCancelled else { return nil }
            await waitForAgents()
            guard turn?.serial == serial else { return nil }
        }
        guard var next = turn, next.serial == serial else { return nil }
        let before = (try? store.history(chat).count) ?? 0
        let taken = takeAgentMail(chat: chat, store, limit: agentRoom(chat))
        agentMail[chat, default: 0] += taken.count
        guard let history = try? store.history(chat), let first = history.dropFirst(before).first else { return nil }
        next.message = first.id
        next.awaiting = false
        next.answered = false
        next.live += taken.reduce(0) { $0 + dependencies.tokens.count($1) }
        turn = next
        broadcastState()
        guard let settings = try? store.settings(),
              let plan = try? plan(store, chat: chat, settings: settings, remote: remote, draft: 0).plan else { return history }
        return zip(history, plan.keep).filter(\.1).map(\.0)
    }

    /// Suspend until an agent changes, or the turn is cancelled.
    private func waitForAgents() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { agentWaits.append($0) }
        } onCancel: {
            Task { await self.agentsMoved() }
        }
    }

    /// Wake whatever waits on the agents to look again.
    func agentsMoved() {
        let waits = agentWaits
        agentWaits.removeAll()
        for wait in waits { wait.resume() }
    }

    /// The pictures of `history` as a round sends them.
    func enclosures(_ history: [Message], images: Bool) -> [Int64: [Enclosure]]? {
        sources?.enclosures(history, images: images)
    }

    /// An agent started, changed or ended, or a message arrived: the waiting turn looks
    /// again, agents waiting for a slot start, an idle chat with news gets a turn, and the
    /// screen learns it.
    func agentsChanged() {
        agentsMoved()
        wakeWaiting()
        deliverAgentMail()
        broadcastState()
    }

    /// Nothing runs: the first chat its agents wrote to gets their messages, and a turn that
    /// reads them, while it may take more before the user writes again.
    func deliverAgentMail() {
        guard turn == nil, remote, let store else { return }
        for chat in dependencies.agents.wakingChats where turn == nil && agentRoom(chat) > 0 {
            guard (try? store.list())?.contains(where: { $0.id == chat }) == true else { continue }
            let taken = takeAgentMail(chat: chat, store, limit: agentRoom(chat))
            agentMail[chat, default: 0] += taken.count
            do {
                try resend(chat: chat, images: true, settings: try store.settings(), store)
            } catch {
                report(error, request: "agents")
                unreported = (error as? DuskError)?.code ?? error.localizedDescription
            }
        }
    }

    /// Tell whoever listens how things stand: agents change in bursts (each call, each
    /// usage report), so the news goes out at most every `stateInterval`.
    func broadcastState() {
        guard !subscribers.isEmpty, !stateQueued else { return }
        stateQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: Self.stateInterval)
            await self?.sendState()
        }
    }

    private static let stateInterval: Duration = .milliseconds(100)

    private func sendState() {
        stateQueued = false
        guard let store, let snapshot = try? snapshot(store, error: nil) else { return }
        broadcast(.snapshot(snapshot))
    }

    // MARK: The one place for a command

    /// Wait until the turn `serial` has no command pending: the chat and its agents show
    /// their calls one at a time. Throws once the turn is gone or the caller is stopped.
    func waitForPending(_ serial: UInt64) async throws {
        while let current = turn, current.serial == serial, current.pending != nil {
            try Task.checkCancellation()
            await withCheckedContinuation { pendingWaits.append($0) }
        }
        try Task.checkCancellation()
        guard turn?.serial == serial else { throw DuskError.stopped }
    }

    /// The pending command was answered or withdrawn: the next waiting call may show.
    func pendingFreed() {
        let waits = pendingWaits
        pendingWaits.removeAll()
        for wait in waits { wait.resume() }
    }

    // MARK: Stopping

    /// The user stopped agent `id`: it and every agent below it stop.
    func stopAgent(_ id: String) throws {
        guard dependencies.agents.record(id) != nil else { throw DuskError.stale }
        halt(dependencies.agents.family(id))
    }

    /// The chat stopped: all its agents stop.
    func stopAgents(chat: Int64) {
        halt(dependencies.agents.agents(chat: chat).filter(\.status.busy))
    }

    private func halt(_ family: [AgentRecord]) {
        let book = dependencies.agents
        let names = Set(family.map(\.name))
        // A call of theirs waiting for the user is withdrawn.
        if var current = turn, let pending = current.pending, let agent = pending.command.agent, names.contains(agent) {
            pending.reply.cancel()
            approved[pending.command.id] = nil
            try? store?.record(message: current.message, activity: ActivityStep(pending.command, output: "", stopped: true))
            current.pending = nil
            current.native = nil
            turn = current
        }
        for record in family {
            book.drop(record.id)
            if let task = agentTasks[record.id] {
                // Its loop reports the stop.
                task.cancel()
            } else if record.status == .waiting {
                book.update(record.id, save: true) {
                    $0.status = .stopped
                    $0.finished = stamp
                }
                tellAsker(record, AgentLetter.stoppedBeforeStart, wakes: false)
            }
        }
        pendingFreed()
        agentsMoved()
    }

    /// Tell the thread that asked `record` how it ended. A stop wakes no reader that is not
    /// at work: it waits for the reader's next round.
    func tellAsker(_ record: AgentRecord, _ words: String, wakes: Bool) {
        let content = AgentLetter.compose(header: AgentLetter.header(name: record.name, id: record.id), words)
        let to: AgentRecipient = record.parent.map { .agent($0) } ?? .chat(record.chat)
        let live = switch to {
        case .chat: turn?.chat == record.chat
        case let .agent(parent): dependencies.agents.record(parent)?.working == true
        }
        deliver(AgentMail(to: to, chat: record.chat, from: record.id, content: content, wakes: wakes || live))
    }
}
