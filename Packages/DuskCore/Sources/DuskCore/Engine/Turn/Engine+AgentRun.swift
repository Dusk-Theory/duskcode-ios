// An agent at work (the original's agent runner and its report, runtime/agent/messages
// /mail.rs `wake` and `report`): a provider loop of its own, in the background, with the
// agent's system prompt, its conversation (`AgentBook.history`) and the tools of its brief.
// Its calls go through `route` like the chat's: the same gate, the same approvals, recorded
// in the chat's activity under the agent's name. `ask_agent`, `message_parent` and
// `agent_state` it calls here. Each answer goes to the thread that asked it; a message that
// came meanwhile starts the next round; a stop or a failure is reported the same way.
import Foundation

extension Engine {
    /// Start agent `id`'s loop on its conversation, with the running turn's provider, model
    /// and folders. Its chat's turn must be running.
    func launchAgent(_ id: String) {
        let book = dependencies.agents
        guard let current = turn, let record = book.record(id), record.chat == current.chat, agentTasks[id] == nil else { return }
        let request: CompletionRequest
        do {
            request = try agentRequest(record, current)
        } catch {
            book.update(id, save: true) {
                $0.status = .failed
                $0.finished = stamp
            }
            tellAsker(record, AgentLetter.failed((error as? ToolFailure)?.message ?? "it could not start"), wakes: true)
            return
        }
        // What waited for it joins its conversation before it starts.
        book.remember(id, book.take(.agent(id)).map { Message(role: "user", content: $0.content) })
        book.update(id, save: true) { record in
            record.status = .working
            record.phase = .planning
            record.note = ""
            record.finished = nil
        }
        agentText[id] = ""
        let provider = dependencies.provider
        let handlers = CompletionHandlers(
            event: { [weak self] event in await self?.agentEvent(id, event) },
            ask: { [weak self] command in
                guard let self else { throw CancellationError() }
                return try await self.agentCall(id, command)
            },
            inbox: { [weak self] in await self?.agentInbox(id) ?? [] }
        )
        agentTasks[id] = Task { [weak self] in
            var request = request
            request.history = book.history(id)
            while true {
                do {
                    let answer = try await provider.complete(request, handlers: handlers)
                    guard let next = await self?.agentAnswered(id, answer) else { return }
                    request.history = next
                } catch {
                    await self?.agentEnded(id, error)
                    return
                }
            }
        }
    }

    /// The agent's request: its brief within the tools the chat is offered now, in Main mode
    /// so an orchestrator hands out the work it cannot do itself (the original's modes.rs).
    private func agentRequest(_ record: AgentRecord, _ current: Turn) throws -> CompletionRequest {
        guard let library = dependencies.catalog, let store else { throw ToolFailure("agents are not available here") }
        let settings = current.settings
        guard let node = library.enabled(.agent, settings.catalog).first(where: { $0.name == record.agent }) else {
            throw ToolFailure("agent \(record.agent) is gone")
        }
        var chat = settings
        chat.mode = .main
        let offered = dependencies.tools.specs(chat, unattended: current.unattended,
                                               mode: fullAccess(current) ? ToolGate.fullAccess : "")
        let asks = AskAgentTool.reachable(library, settings.catalog, asker: node)
        let brief = AgentBrief.make(record.agent == AgentBrief.general ? nil : node, master: try store.settings().prompt,
                                    offered: offered.map(\.name),
                                    skillsOn: Set(library.enabled(.skill, settings.catalog).map(\.name)),
                                    delegates: record.depth < AgentBook.maxDepth && !asks.isEmpty)
        agentTools[record.id] = Set(brief.tools)
        var tools = offered.filter { brief.tools.contains($0.name) }.map { spec -> ToolSpec in
            guard spec.name == AskAgentTool.name else { return spec }
            return ToolSpec(name: spec.name, description: AskAgentTool.description(listing: asks), schema: spec.schema)
        }
        let own: [any AgentTool] = [MessageParentTool(), AgentStateTool()]
        tools += own.map { ToolSpec(name: $0.name, description: $0.description, schema: $0.schema) }
        var child = settings
        child.prompt = SystemPrompt.compose(user: brief.prompt, notes: brief.notes + current.notes)
        // An effort the asker chose is sent, as the original runs the agent with it.
        if let effort = record.effort {
            child.effort = effort
            child.sendEffort = true
        }
        return CompletionRequest(settings: child, key: keys[settings.endpoint] ?? "", history: [], trimAt: current.trimAt,
                                 tools: tools)
    }

    /// What the agent's provider reports: its usage, and its text for the report of a stop.
    private func agentEvent(_ id: String, _ event: CompletionEvent) {
        switch event {
        case let .meter(input, output):
            dependencies.agents.update(id) { $0.tokens = Self.saturating($0.tokens, Self.saturating(input, output)) }
        case let .delta(text):
            agentText[id, default: ""] += text
        default:
            break
        }
    }

    /// One call of agent `id`: checked against its brief, then answered here or routed as
    /// the chat's would be.
    private func agentCall(_ id: String, _ command: Command) async throws -> String {
        let book = dependencies.agents
        guard let record = book.record(id), record.working else { throw CancellationError() }
        var command = command
        command.agent = record.name
        // Its text between calls is its own: the chat shows its answer.
        command.note = nil
        agentText[id] = ""
        book.update(id) { record in
            record.calls += 1
            record.current = command
            if record.phase == .planning, command.tool != AgentStateTool.name { record.phase = .executing }
        }
        defer { book.update(id) { $0.current = nil } }
        let name = command.tool ?? TerminalTool.name
        guard agentTools[id]?.contains(name) == true else { return "Refused: \(record.name) may not use \(name)." }
        switch name {
        case AskAgentTool.name, MessageParentTool.name, AgentStateTool.name:
            return try own(command, of: record)
        default:
            guard let current = turn, current.chat == record.chat else { throw CancellationError() }
            let serial = current.serial
            switch try await route(command, turn: serial) {
            case let .done(output):
                return output
            case let .waiting(reply, id, native):
                let answer = try await reply.wait()
                guard native else { return answer }
                return try await resume(id, answer: answer, turn: serial)
            }
        }
    }

    /// A call of one of the agent tools, answered here and recorded as a step.
    private func own(_ command: Command, of record: AgentRecord) throws -> String {
        guard let library = dependencies.catalog else { throw CancellationError() }
        let tool: any AgentTool = switch command.tool {
        case AskAgentTool.name: AskAgentTool(library: library)
        case MessageParentTool.name: MessageParentTool()
        default: AgentStateTool()
        }
        var command = command
        command.accessClass = .read
        command.text = tool.name
        var output: String
        var code = 0
        do {
            let call = try ToolCall.parse(command.arguments ?? "", for: tool)
            command.text = Self.line(tool.summary(call.arguments), or: tool.name)
            output = try answer(tool.name, call.arguments, of: record)
        } catch let failure as ToolFailure {
            output = Self.failed(failure)
            code = 1
        }
        if let current = turn, current.chat == record.chat {
            output = try self.record(command, output: output, report: Report(code: code), turn: current.serial)
        }
        return output
    }

    private func answer(_ tool: String, _ arguments: ToolArguments, of record: AgentRecord) throws -> String {
        switch tool {
        case AskAgentTool.name:
            return try askAgent(try AskAgentTool.ask(arguments), chat: record.chat, asker: record.id)
        case MessageParentTool.name:
            let text = arguments.string("text") ?? ""
            guard !text.isBlank else { throw ToolFailure("text is empty") }
            tellAsker(record, text, wakes: true)
            return "sent"
        default:
            guard let phase = arguments.string("phase").flatMap(AgentPhase.init) else { throw ToolFailure("unknown phase") }
            let note = String((arguments.string("note") ?? "").prefix(AgentStateTool.maxNote))
            dependencies.agents.update(record.id, save: true) {
                $0.phase = phase
                $0.note = note
            }
            return "phase: \(phase.rawValue)"
        }
    }

    /// Messages that came for the agent join its conversation between its steps.
    private func agentInbox(_ id: String) -> [String] {
        let book = dependencies.agents
        let taken = book.take(.agent(id)).map(\.content)
        book.remember(id, taken.map { Message(role: "user", content: $0) })
        return taken
    }

    /// The agent answered: its asker hears it. What came for it meanwhile starts its next
    /// round (the conversation to send) while its chat's turn runs; otherwise it is done, or
    /// waits for that turn.
    private func agentAnswered(_ id: String, _ answer: String) -> [Message]? {
        let book = dependencies.agents
        guard let record = book.record(id) else { return nil }
        book.remember(id, [Message(role: "assistant", content: answer)])
        let more = turn?.chat == record.chat ? book.take(.agent(id)) : []
        book.remember(id, more.map { Message(role: "user", content: $0.content) })
        let waits = book.hasMail(.agent(id))
        book.update(id, save: true) { record in
            record.answer = answer
            guard more.isEmpty else { return }
            record.status = waits ? .waiting : .finished
            record.phase = .done
            record.finished = stamp
        }
        tellAsker(record, AgentLetter.finished(answer), wakes: true)
        guard more.isEmpty else { return book.history(id) }
        ended(id)
        return nil
    }

    /// The agent's loop ended without an answer: stopped or failed. Its asker hears how.
    private func agentEnded(_ id: String, _ error: any Error) {
        let book = dependencies.agents
        let stopped = error is CancellationError || (error as? DuskError) == .stopped
        let soFar = agentText[id] ?? ""
        book.update(id, save: true) { record in
            record.status = stopped ? .stopped : .failed
            record.finished = stamp
            if stopped { record.answer = soFar }
        }
        let words = stopped ? AgentLetter.stopped(soFar)
            : AgentLetter.failed((error as? DuskError)?.code ?? (error as? ToolFailure)?.message ?? "the provider call failed")
        // A stop the user made wakes nobody who is not at work; a failure is news.
        if let record = book.record(id) { tellAsker(record, words, wakes: !stopped) }
        ended(id)
    }

    private func ended(_ id: String) {
        agentTasks[id] = nil
        agentTools[id] = nil
        agentText[id] = nil
        agentsChanged()
    }
}
