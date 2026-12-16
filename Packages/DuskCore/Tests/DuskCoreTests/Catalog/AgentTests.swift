// Agents: the brief (tools within the chat's, never another agent), the listing of
// `ask_agent`, and a run through the engine with its approvals, unattended refusals and
// budget.
import Foundation
import Testing
@testable import DuskCore

private func tool(_ id: Int64, _ name: String, _ arguments: String) -> Command {
    Command(id: id, text: name, server: endpoint, timeout: 10, tool: name, arguments: arguments)
}

private func ask(_ agent: String, _ task: String = "look around") -> Command {
    tool(1, AskAgentTool.name, #"{"agent":"\#(agent)","task":"\#(task)"}"#)
}

/// A chat with the agent `helper` (tools: echo, poke, terminal, ask_agent) beside `general`.
/// Its folders live as long as the value.
private struct AgentChat {
    let catalog = CatalogFixture()
    let f: Fixture

    init(access: String = "ask") async throws {
        try catalog.ship(.agent, "helper", skillText("helper", "Helps.", front: "tools: [echo, poke, terminal, ask_agent]\n",
                                                     body: "You help."))
        let tools = ToolCatalog([TerminalTool(), EchoTool(), EchoTool(name: "poke", access: .write)])
        f = try await Fixture(tools: tools, catalog: catalog.library, access: access)
        try await f.connect()
    }
}

/// The agent's request is the one whose only message is its task.
private func isAgent(_ request: CompletionRequest) -> Bool {
    !request.tools.contains { $0.name == AskAgentTool.name }
}

@Test func aBriefKeepsTheAgentWithinTheChatsTools() throws {
    let offered = ["terminal", "read_file", "tasks", "ask_agent", "load_skill"]
    let node = try CatalogNode.parse(skillText(
        "r", front: "tools: [read_file, terminal, ask_agent, web_fetch, load_skill]\nskills: [tdd, off]\n", body: "Review."), kind: .agent, name: "r")
    let brief = AgentBrief.make(node, master: "Master.", offered: offered, skillsOn: ["tdd"])
    // Ordered as the chat's, nothing the chat lacks, never another agent.
    #expect(brief.tools == ["terminal", "read_file", "load_skill"])
    #expect(brief.prompt == "Review." && brief.agent == "r")
    #expect(brief.notes.count == 2 && brief.notes[1].contains("tdd.") && !brief.notes[1].contains("off"))

    // No list: every tool the chat has, except the board and agents.
    let general = AgentBrief.make(nil, master: "Master.", offered: offered, skillsOn: [])
    #expect(general.tools == ["terminal", "read_file", "load_skill"] && general.prompt == "Master.")
    #expect(general.agent == AgentBrief.general && general.notes == [AgentBrief.rules])

    // Skills are pointed to only when the agent can load them.
    let noLoader = AgentBrief.make(node, master: "", offered: ["read_file"], skillsOn: ["tdd"])
    #expect(noLoader.tools == ["read_file"] && noLoader.notes == [AgentBrief.rules])
    #expect(AgentBrief.make(node, master: "", offered: [], skillsOn: []).tools.isEmpty)
}

@Test func askAgentListsReachableAgentsGeneralFirstWithinItsCaps() throws {
    let f = CatalogFixture()
    try f.ship(.agent, "scout", skillText("scout", String(repeating: "d", count: 900)))
    try f.ship(.agent, "leaf", skillText("leaf", front: "entry: false\n"))
    try f.add(.agent, "mine", skillText("mine"))
    try f.add(.agent, "general", skillText("general", "An impostor."))
    let library = f.library
    #expect(library.entries(.agent).map(\.name) == ["general", "leaf", "scout", "mine"])
    let tool = AskAgentTool(library: library)
    var settings = Settings()
    #expect(AskAgentTool.reachable(library, settings.catalog).map(\.name) == ["general", "scout"])
    let listing = tool.description(for: settings)
    #expect(listing.contains("- general: Works like this chat") && !listing.contains("Impostor") && !listing.contains("leaf"))
    #expect(listing.contains("- scout: " + String(repeating: "d", count: AskAgentTool.maxListedCharacters) + "\n") == false)
    #expect(listing.hasSuffix("- scout: " + String(repeating: "d", count: AskAgentTool.maxListedCharacters)))
    #expect(tool.isOffered(settings))

    settings.catalog.off = ["agent/general", "agent/scout"]
    #expect(!tool.isOffered(settings))
    let many = (0..<50).map { CatalogNode.stub("a\($0)") }
    #expect(AskAgentTool.listing(many).split(separator: "\n").count == AskAgentTool.maxListed + 1)
}

@Test func anAgentWorksInItsOwnContextAndReportsBack() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        guard isAgent(request) else { return try await handlers.ask(ask("helper", "find the bug")) }
        let echoed = try await handlers.ask(tool(101, "echo", #"{"text":"hi"}"#))
        let nested = try await handlers.ask(ask("general"))
        return "found it after " + echoed + "; " + nested
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let child = try #require(f.provider.requests.last)
    #expect(child.history.map(\.content) == ["find the bug"] && child.history.map(\.role) == ["user"])
    #expect(child.settings.prompt.hasPrefix("You help.\n\n" + AgentBrief.rules))
    #expect(child.tools.map(\.name) == ["terminal", "echo", "poke"])
    let report = try #require(done.messages.last?.content)
    #expect(report.hasPrefix("Report of agent helper (2 tool calls)") && report.contains("found it after echo: hi"))
    #expect(report.contains("Refused: helper may not use ask_agent."))
    // The chat's activity shows the agent's call, then the chat's own.
    let steps = done.messages[0].actions
    #expect(steps.map(\.tool) == ["echo", "ask_agent"] && steps.map(\.agent) == ["helper", nil])
}

@Test func anAgentsWriteStillAsksAndAnUnknownAgentIsAnError() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        guard isAgent(request) else {
            let missing = try await handlers.ask(tool(2, AskAgentTool.name, #"{"agent":"nobody","task":"x"}"#))
            return missing + "|" + (try await handlers.ask(ask("helper")))
        }
        return try await handlers.ask(tool(102, "poke", #"{"text":"w"}"#))
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let waiting = try await f.command()
    #expect(waiting.id == 102 && waiting.agent == "helper" && waiting.accessClass == .write)
    _ = try await f.engine.execute(.approveTool(id: 102))
    let done = try await f.idle()
    let answer = try #require(done.messages.last?.content)
    #expect(answer.hasPrefix("Error: no agent nobody") && answer.contains("echo: w"))
}

@Test func anUnattendedAgentOnlyReads() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        guard isAgent(request) else { return try await handlers.ask(ask("helper")) }
        let command = try await handlers.ask(call(103, "ls"))
        return request.tools.map(\.name).joined(separator: ",") + "|" + command
    }
    let state = try await f.engine.execute(.createProject(project: Project(id: 0, name: "Demo", path: "demo", note: "")))
    _ = try await f.engine.execute(.ask(project: try #require(state.project?.id), text: "check"))
    let done = try await f.idle()
    let answer = try #require(done.messages.last?.content)
    #expect(answer.contains("echo|Refused: helper may not use terminal."))
}

@Test func anAgentStopsAtItsCallBudget() async throws {
    let chat = try await AgentChat()
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        guard isAgent(request) else { return try await handlers.ask(ask("helper")) }
        for id in 200..<300 { _ = try await handlers.ask(tool(Int64(id), "echo", #"{"text":"x"}"#)) }
        return "never"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let answer = try #require(done.messages.last?.content)
    #expect(answer.hasPrefix("Agent helper stopped before its report: it used its \(AgentBudget.standard.calls) tool calls."))
    let echoes = done.messages[0].actions.filter { $0.agent == "helper" }
    #expect(echoes.count == AgentBudget.standard.calls)
}

@Test func anAgentInFullAccessHasTheLargerBudget() async throws {
    #expect(AgentBudget.of(fullAccess: true) == AgentBudget(calls: 200, grace: 3, time: .seconds(3600), tokens: 4_000_000,
                                                            report: 64_000))
    #expect(AgentBudget.of(fullAccess: false) == .standard)
    let chat = try await AgentChat(access: "bypass")
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    let calls = AgentBudget.standard.calls + 10
    f.provider.run { request, handlers in
        guard isAgent(request) else { return try await handlers.ask(ask("helper")) }
        for id in 200..<(200 + calls) { _ = try await handlers.ask(tool(Int64(id), "echo", #"{"text":"x"}"#)) }
        return "all done"
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let done = try await f.idle()
    let answer = try #require(done.messages.last?.content)
    #expect(answer.hasPrefix("Report of agent helper (\(calls) tool calls)"))
    #expect(answer.hasSuffix("all done"))
}

extension CatalogNode {
    static func stub(_ name: String) -> CatalogNode {
        CatalogNode(kind: .agent, name: name, description: "D.", entry: true, links: [], tools: nil, skills: [],
                    source: nil, tags: [], body: "B.")
    }
}

@Test func theShippedAgentsReadAndNameOnlyTheAppsTools() throws {
    let library = CatalogLibrary(user: URL.temporaryDirectory.appending(path: "none-\(UUID().uuidString)"))
    let agents = library.entries(.agent)
    #expect(agents.map(\.name) == ["general", "code-reviewer", "qa-engineer", "scout"])
    #expect(agents.allSatisfy { $0.builtIn && $0.problem == nil && $0.isOn(.default) && $0.node?.entry == true })
    let known = Set(ToolCatalog.standard.with(library: library).names)
    let skills = Set(library.entries(.skill).map(\.name))
    for agent in agents.dropFirst() {
        let node = try #require(agent.node)
        #expect(Set(node.tools ?? []).isSubset(of: known), "\(node.name)")
        #expect(Set(node.skills).isSubset(of: skills), "\(node.name)")
    }
}
