// The tool calls of the running turn. The terminal, and every native call the user must
// allow, wait as the turn's `Command`; a read-class native tool runs here at once; an
// allowed call runs once the app sends `.approveTool`. Every native call is checked
// against its schema first and leaves a step with its summary.
import Foundation

/// Where a tool call stands after `Engine.route`.
enum ToolRoute: Sendable {
    /// Answered: what the model reads.
    case done(String)
    /// Waiting for the app or the user. `native` calls run after `approve`
    /// (`Engine.resume`); for the rest the reply is the answer.
    case waiting(Reply, id: Int64, native: Bool)
}

extension Engine {
    /// A native call the user allowed, with its checked arguments.
    struct Allowed {
        let tool: any AgentTool
        let call: ToolCall
        let command: Command
    }

    /// One tool call of the turn with `serial`. The caller waits on a reply without
    /// holding the engine, so an engine nobody uses can go away mid-turn. A call the model
    /// got wrong (bad arguments, a refused path) is answered with the reason and the turn
    /// goes on; only a stop ends it.
    ///
    /// An unattended turn outside Full access never shows a call that would wait for the
    /// user: the terminal and every native call `ToolGate` does not let run alone are
    /// answered with a refusal and leave a failed step (D23). In Full access they go to the
    /// app as in any turn, which runs them without asking. The chat's own call to a tool this
    /// turn does not offer, or one outside the chat's mode, is refused the same way,
    /// whatever the access mode.
    func route(_ command: Command, turn serial: UInt64) async throws -> ToolRoute {
        guard let current = turn, current.serial == serial else { throw DuskError.stopped }
        let requested = command.tool ?? TerminalTool.name
        if command.agent == nil, let refusal = refusal(requested, current) {
            var command = command
            if command.text.isBlank { command.text = requested }
            return .done(try record(command, output: refusal, report: Report(code: 1), turn: serial))
        }
        let mode = fullAccess(current) ? ToolGate.fullAccess : ""
        if command.isTerminal, ToolGate.decide(.shell, mode: mode, unattended: current.unattended) == .refuse {
            return .done(try record(command, output: ToolGate.unattendedRefusal, report: Report(code: 1), turn: serial))
        }
        if command.isTerminal, command.background {
            do {
                var command = command
                command.name = try backgroundName(command, chat: current.chat)
                try await waitForPending(serial)
                return .waiting(try present(command, turn: serial), id: command.id, native: false)
            } catch let failure as ToolFailure {
                return .done(try record(command, output: Self.failed(failure), report: Report(code: 1), turn: serial))
            }
        }
        guard !command.isTerminal else {
            try await waitForPending(serial)
            return .waiting(try present(command, turn: serial), id: command.id, native: false)
        }
        guard let name = command.tool, var tool = dependencies.tools.tool(named: name) else { throw DuskError.unknownTool }
        if command.agent == nil, tool is TasksTool, !current.unattended,
           let board = dependencies.tools.teamBoard(current.settings), let store,
           let policy = try? store.policy(chat: current.chat), let latest = try? store.settings(),
           policy.effectiveMode(default: latest.mode) == .team, latest.terminalTool,
           !latest.toolsOff.contains(AskAgentTool.name), !latest.toolsOff.contains(TasksTool.name) {
            tool = board
        }
        var command = command
        command.accessClass = tool.access
        let call: ToolCall
        do {
            call = try ToolCall.parse(command.arguments ?? "", for: tool)
        } catch let failure as ToolFailure {
            return .done(try record(command, output: Self.failed(failure), report: Report(code: 1), turn: serial))
        }
        command.text = Self.line(tool.summary(call.arguments), or: name)
        if ToolGate.decide(tool.access, mode: mode, unattended: current.unattended) == .refuse {
            return .done(try record(command, output: ToolGate.unattendedRefusal, report: Report(code: 1), turn: serial))
        }
        guard ToolGate.runsUnasked(tool.access) else {
            try await waitForPending(serial)
            return .waiting(try present(command, native: call, turn: serial), id: command.id, native: true)
        }
        return .done(try await perform(tool, call, command, turn: serial))
    }

    /// After the user answered native call `id`: run it if allowed; a declined call's
    /// answer is the result (already recorded by `answer`).
    func resume(_ id: Int64, answer: String, turn serial: UInt64) async throws -> String {
        guard let allowed = approved.removeValue(forKey: id) else { return answer }
        return try await perform(allowed.tool, allowed.call, allowed.command, turn: serial)
    }

    /// The user allowed the pending native call `id`: the waiting `dispatch` runs it and
    /// records its step. `dusk.finished` without a turn, `dusk.stale` when `id` is not the
    /// pending native call.
    func approve(_ id: Int64) throws {
        guard var turn else { throw DuskError.finished }
        guard let (command, reply) = turn.pending, command.id == id, let call = turn.native,
              let tool = dependencies.tools.tool(named: call.tool) else { throw DuskError.stale }
        turn.pending = nil
        turn.native = nil
        self.turn = turn
        pendingFreed()
        approved[id] = Allowed(tool: tool, call: call, command: command)
        guard reply.fulfil("") else {
            approved[id] = nil
            throw DuskError.cancelled
        }
        announce()
    }

    /// Run a checked call off the actor and record what came of it.
    private func perform(_ tool: any AgentTool, _ call: ToolCall, _ command: Command, turn serial: UInt64) async throws -> String {
        guard let turn, turn.serial == serial else { throw DuskError.stopped }
        let context = toolContext(turn)
        // On screen while it runs; `record` takes it off.
        var running = command
        running.message = turn.message
        self.turn?.running = running
        announce()
        let started = ContinuousClock.now
        var report = Report(code: 0)
        let text: String
        var image: String?
        do {
            let output = try await tool.run(call.arguments, context: context)
            text = output.text
            report.changes = output.changes
            image = output.image
        } catch let failure as ToolFailure {
            text = Self.failed(failure)
            report.code = 1
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Words from the system may name paths outside the scope: the model gets none.
            text = "Error: \(tool.name) failed."
            report.code = 1
        }
        let passed = (ContinuousClock.now - started).components
        report.elapsed = passed.seconds * 1000 + passed.attoseconds / 1_000_000_000_000_000
        try Task.checkCancellation()
        return try record(command, output: text, report: report, image: image, turn: serial)
    }

    /// Store the step of a native call with the turn's message and show it; the turn goes
    /// on with `output`.
    func record(_ command: Command, output: String, report: Report, image: String? = nil,
                turn serial: UInt64) throws -> String {
        guard var turn, turn.serial == serial, let store else { throw DuskError.stopped }
        var command = command
        command.root = turn.root
        command.message = turn.message
        try store.record(message: turn.message, activity: ActivityStep(command, output: output, report: report, image: image))
        // An agent's calls fill its own context, not the chat's.
        if command.agent == nil { turn.live += dependencies.tokens.count(command.text) + dependencies.tokens.count(output) }
        turn.running = nil
        self.turn = turn
        // The step (and whatever the tool changed, such as the board) reaches the screen now.
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: nil) { broadcast(.snapshot(snapshot)) }
        return output
    }

    /// Why the chat's own call to `tool` is refused, if it is. Deny by default: the tool must
    /// be one this turn offers (`ToolCatalog.offered`: Allow tools, `toolsOff`, the tool's own
    /// switches, the turn's mode), so a model that names a hidden tool gets nothing, and one
    /// the chat's mode keeps now. An agent's calls are checked against its brief instead.
    private func refusal(_ tool: String, _ turn: Turn) -> String? {
        if let mode = refusingMode(tool, turn) { return ToolGate.modeRefusal(tool, mode: mode) }
        guard dependencies.tools.offered(turn.settings).contains(where: { $0.name == tool }) else {
            return ToolGate.notOffered(tool)
        }
        return nil
    }

    /// The mode that refuses the chat's call to `tool`, if one does: the turn's, or the
    /// chat's mode now, so a narrower mode chosen during the turn applies at once while a
    /// wider one waits for the next turn.
    private func refusingMode(_ tool: String, _ turn: Turn) -> ChatMode? {
        var modes = [turn.settings.mode]
        if let store, let policy = try? store.policy(chat: turn.chat), let stored = try? store.settings() {
            modes.append(policy.effectiveMode(default: stored.mode))
        }
        return modes.first { !ToolGate.permits(tool, in: $0) }
    }

    func toolContext(_ turn: Turn) -> ToolContext {
        let chat = turn.chat
        let board = TaskBoardAccess(
            load: { [weak self] in try await self?.board(chat) ?? [] },
            save: { [weak self] tasks in try await self?.saveBoard(chat, tasks) }
        )
        var services = dependencies.services
        // Nobody is there to answer the app's prompt, whatever the mode: open_url needs a tap.
        if turn.unattended { services.openURL = { _, _ in .declined } }
        let full = fullAccess(turn)
        return ToolContext(chat: chat, scope: full ? turn.fullScope ?? turn.scope : turn.scope, reads: reads,
                           differ: dependencies.differ, board: board, connectors: turn.connectors,
                           catalog: turn.settings.catalog, agents: agentRunner(chat: chat, asker: nil), services: services,
                           now: dependencies.now, fullAccess: full, jobs: dependencies.jobs)
    }

    private func board(_ chat: Int64) throws -> [AgentTask] {
        guard let store else { throw DuskError.notOpen }
        return try store.tasks(chat: chat)
    }

    private func saveBoard(_ chat: Int64, _ tasks: [AgentTask]) throws {
        guard let store else { throw DuskError.notOpen }
        try store.setTasks(chat: chat, tasks: tasks)
    }

    static func failed(_ failure: ToolFailure) -> String { "Error: " + failure.message }

    /// The first line of a summary, capped for the step row; `fallback` when it is blank.
    static func line(_ summary: String, or fallback: String) -> String {
        let first = summary.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return first.isBlank ? fallback : String(first.prefix(200))
    }
}
