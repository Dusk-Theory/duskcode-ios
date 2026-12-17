// Agents at work through the engine, as in the original: `ask_agent` returns at once, the
// agents work in the background and at the same time, their messages reach the chat, which
// waits for them; a thread asked again goes on; limits, stops and approvals hold.
import Foundation
import Testing
@testable import DuskCore

private func tool(_ id: Int64, _ name: String, _ arguments: String) -> Command {
    Command(id: id, text: name, server: endpoint, timeout: 10, tool: name, arguments: arguments)
}

private func ask(_ id: Int64, _ agent: String?, _ task: String, thread: String? = nil) -> Command {
    var fields = [#""task":"\#(task)""#]
    if let agent { fields.append(#""agent":"\#(agent)""#) }
    if let thread { fields.append(#""thread":"\#(thread)""#) }
    return tool(id, AskAgentTool.name, "{" + fields.joined(separator: ",") + "}")
}

/// A chat with the agent `helper` (tools: echo, poke, terminal, ask_agent; no links) beside
/// `general`. Its folders live as long as the value.
private struct AgentChat {
    let catalog = CatalogFixture()
    let f: Fixture

    init(access: String = "ask", _ change: (inout Settings) -> Void = { _ in }) async throws {
        try catalog.ship(.agent, "helper", skillText("helper", "Helps.", front: "tools: [echo, poke, terminal, ask_agent]\n",
                                                     body: "You help."))
        let tools = ToolCatalog([TerminalTool(), EchoTool(), EchoTool(name: "poke", access: .write)])
        f = try await Fixture(tools: tools, catalog: catalog.library, access: access)
        try await f.connect(change)
    }
}

/// An agent's request carries the agents' own tools; the chat's does not.
private func isAgent(_ request: CompletionRequest) -> Bool {
    request.tools.contains { $0.name == MessageParentTool.name }
}

/// The task an agent's request starts with, without the header.
private func task(_ request: CompletionRequest) -> String {
    request.history.first.map { $0.content.split(separator: "\n", maxSplits: 1).last.map(String.init) ?? "" } ?? ""
}

/// The messages from agents in the chat's request.
private func letters(_ request: CompletionRequest) -> [AgentLetter.Read] {
    request.history.filter { $0.role == Message.agent }.map { AgentLetter.Read($0.content) }
}

/// The name `ask_agent` gave the agent.
private func name(_ reply: String) -> String { String(reply.prefix { $0 != " " }) }

@Test func twoAgentsWorkAtOnceAndBothAnswersReachTheChat() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    let started = Counter()
    f.provider.run { request, handlers in
        if isAgent(request) {
            started.add()
            // Neither answers before both are at work.
            _ = try await eventually { started.value >= 2 ? true : nil }
            let echoed = try await handlers.ask(tool(task(request) == "a" ? 101 : 102, "echo", #"{"text":"\#(task(request))"}"#))
            return "answer \(task(request)) after \(echoed)"
        }
        let read = letters(request)
        guard read.isEmpty else { return "read " + read.map(\.body).sorted().joined(separator: " + ") }
        let first = try await handlers.ask(ask(1, "helper", "a"))
        let second = try await handlers.ask(ask(2, nil, "b"))
        #expect(first.contains("(agent helper, thread ") && first.contains("works on it in the background"))
        #expect(second.contains("(agent general, thread "))
        return "asked " + name(first) + " and " + name(second)
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    #expect(started.value == 2)
    let agents = try #require(done.agents)
    #expect(agents.map(\.agent) == ["helper", "general"] && agents.allSatisfy { $0.status == .finished })
    #expect(agents.map(\.answer) == ["answer a after echo: a", "answer b after echo: b"])
    // Both answers came back as messages from the agents, and the chat answered after them.
    let reports = done.messages.filter { $0.role == Message.agent }.map { AgentLetter.Read($0.content) }
    #expect(Set(reports.map(\.name)) == Set(agents.map(\.name)) && reports.allSatisfy { $0.kind == .finished })
    #expect(done.messages.first?.content == "go" && done.messages.last?.role == "assistant")
    let chatRequests = f.provider.requests.filter { !isAgent($0) }
    #expect(Set(chatRequests.flatMap(letters).map(\.body)) == ["answer a after echo: a", "answer b after echo: b"])
    // The agents' calls are in the chat's activity under their names.
    let steps = done.messages.flatMap(\.actions)
    #expect(Set(steps.compactMap(\.agent)) == Set(agents.map(\.name)))
    #expect(steps.filter { $0.agent == nil }.map(\.tool) == ["ask_agent", "ask_agent"])
}

@Test func aThreadAskedAgainGoesOnWithWhatItHad() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    let names = Names()
    f.provider.run { request, handlers in
        if isAgent(request) { return "answer \(request.history.count)" }
        switch letters(request).count {
        case 0:
            names.set(name(try await handlers.ask(ask(1, "helper", "first"))))
            return "asked"
        case 1:
            let again = try await handlers.ask(ask(2, nil, "second", thread: names.value))
            #expect(name(again) == names.value)
            return "asked again"
        default:
            return "done"
        }
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let record = try #require(done.agents?.first)
    #expect(done.agents?.count == 1 && record.name == names.value && record.name == AgentName.of(record.id))
    let runs = f.provider.requests.filter(isAgent)
    #expect(runs.map(\.history.count) == [1, 3])
    let header = AgentLetter.fromChat(1)
    #expect(runs[1].history.map(\.content) == [header + "\nfirst", "answer 1", header + "\nsecond"])
    #expect(runs[0].settings.prompt.hasPrefix("You help.\n\n" + AgentBrief.leaf))
    #expect(runs[0].tools.map(\.name) == ["terminal", "echo", "poke", MessageParentTool.name, AgentStateTool.name])
    #expect(record.answer == "answer 3" && done.messages.last?.content == "done")
}

@Test func anAgentWritesToItsAskerAndSaysWhereItStands() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) {
            let state = try await handlers.ask(tool(101, AgentStateTool.name, #"{"phase":"reviewing","note":"reading"}"#))
            #expect(state == "phase: reviewing")
            #expect(try await handlers.ask(tool(102, MessageParentTool.name, #"{"text":"halfway"}"#)) == "sent")
            // Not in its brief: refused with its name.
            let nested = try await handlers.ask(ask(103, nil, "more"))
            return "done; " + nested
        }
        if letters(request).isEmpty { _ = try await handlers.ask(ask(1, "helper", "work")) }
        return "ok"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let record = try #require(done.agents?.first)
    let reports = done.messages.filter { $0.role == Message.agent }.map { AgentLetter.Read($0.content) }
    #expect(reports.map(\.kind) == [.message, .finished] && reports[0].body == "halfway")
    #expect(reports[1].body == "done; Refused: \(record.name) may not use ask_agent.")
    #expect(record.phase == .done && record.note == "reading" && record.calls == 3)
    let steps = done.messages.flatMap(\.actions).filter { $0.agent == record.name }
    #expect(steps.map(\.tool) == [AgentStateTool.name, MessageParentTool.name])
}

@Test func generalAgentsAskGeneralUpToTheDepthLimit() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) {
            // One that asked answers again with what came back.
            guard request.history.count == 1 else { return request.history.last?.content ?? "" }
            return try await handlers.ask(ask(2, nil, "deeper"))
        }
        guard letters(request).isEmpty else { return "chat done" }
        _ = try await handlers.ask(ask(1, nil, "deeper"))
        return "asked"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let agents = try #require(done.agents)
    #expect(agents.map(\.depth) == [1, 2, 3])
    #expect(agents.last?.answer.hasPrefix("Refused: \(agents[2].name) may not use ask_agent.") == true)
    #expect(f.provider.requests.filter(isAgent).first { $0.history.count == 1 && task($0) == "deeper" }?.tools
        .contains { $0.name == AskAgentTool.name } == true)
}

@Test func aChatOverTheLimitIsToldToWait() async throws {
    let chat = try await AgentChat { $0.maxAgentsAtWork = 1 }
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    let gate = Gate()
    let second = Names()
    f.provider.run { request, handlers in
        if isAgent(request) {
            try await gate.wait()
            return "fine"
        }
        guard letters(request).isEmpty else { return "done" }
        _ = try await handlers.ask(ask(1, "helper", "one"))
        second.set(try await handlers.ask(ask(2, "helper", "two")))
        gate.open()
        return "asked"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    #expect(second.value == "Error: 1 agents are at work or waiting, the limit is 1; wait for one to finish (its answer "
        + "arrives as a message), give the task to one of them with `thread`, or do it yourself")
    #expect(done.agents?.count == 1)
}

@Test func stoppingAnAgentTellsTheChatWhatItHad() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) {
            await handlers.event(.delta("so far this"))
            try await Task.sleep(for: .seconds(60))
            return "never"
        }
        if letters(request).isEmpty { _ = try await handlers.ask(ask(1, "helper", "long")) }
        return "chat " + (letters(request).last?.body ?? "")
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let working = try await eventually {
        try await f.refresh().awaiting == true ? try await f.refresh().agents?.first : nil
    }
    #expect(working.status == .working)
    _ = try await f.engine.execute(.stopAgent(id: working.id))
    let done = try await f.idle()
    #expect(done.agents?.first?.status == .stopped && done.agents?.first?.answer == "so far this")
    #expect(done.messages.last?.content == "chat so far this")
    await #expect(throws: DuskError.stale) { _ = try await f.engine.execute(.stopAgent(id: "nobody")) }
}

@Test func stoppingTheChatStopsItsAgentsAndTheReportWaitsForTheUser() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) {
            try await Task.sleep(for: .seconds(60))
            return "never"
        }
        if request.history.count == 1 { _ = try await handlers.ask(ask(1, "helper", "long")) }
        return "answered " + request.history.map(\.role).joined(separator: ",")
    }
    _ = try await f.engine.execute(.send(text: "go"))
    _ = try await eventually { try await f.refresh().awaiting }
    _ = try await f.engine.execute(.stop)
    let stopped = try await eventually {
        let state = try await f.refresh()
        return state.agents?.first?.status == .stopped ? state : nil
    }
    // The report does not start the chat again: it comes before the user's next message.
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await f.refresh().generating == nil && stopped.generating == nil)
    _ = try await f.engine.execute(.send(text: "next"))
    let done = try await f.idle()
    #expect(done.messages.suffix(3).map(\.role) == [Message.agent, "user", "assistant"])
    #expect(AgentLetter.Read(done.messages[done.messages.count - 3].content).kind == .stopped)
}

@Test func anAgentsWriteStillAsksTheUser() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) { return try await handlers.ask(tool(102, "poke", #"{"text":"w"}"#)) }
        guard letters(request).isEmpty else { return "chat: " + letters(request)[0].body }
        let missing = try await handlers.ask(tool(2, AskAgentTool.name, #"{"agent":"nobody","task":"x"}"#))
        #expect(missing.hasPrefix("Error: no agent nobody"))
        _ = try await handlers.ask(ask(1, "helper", "write"))
        return "asked"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let waiting = try await f.command()
    let record = try #require(try await f.refresh().agents?.first)
    #expect(waiting.id == 102 && waiting.agent == record.name && waiting.accessClass == .write)
    _ = try await f.engine.execute(.approveTool(id: 102))
    let done = try await f.idle()
    #expect(done.messages.last?.content == "chat: echo: w")
}

@Test func anUnattendedAgentGetsNoTerminal() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) {
            let command = try await handlers.ask(call(103, "ls"))
            return request.tools.map(\.name).joined(separator: ",") + "|" + command
        }
        guard letters(request).isEmpty else { return letters(request)[0].body }
        _ = try await handlers.ask(ask(1, "helper", "look"))
        return "asked"
    }
    let state = try await f.engine.execute(.createProject(project: Project(id: 0, name: "Demo", path: "demo", note: "")))
    _ = try await f.engine.execute(.ask(project: try #require(state.project?.id), text: "check"))
    let done = try await f.idle()
    let answer = try #require(done.messages.last?.content)
    #expect(answer.hasPrefix("echo,message_parent,agent_state|Refused: "))
    #expect(answer.hasSuffix(" may not use terminal."))
}

/// A value the script sets and the test reads.
private final class Names: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ""
    var value: String { lock.withLock { stored } }
    func set(_ value: String) { lock.withLock { stored = value } }
}
