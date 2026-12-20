// Modes and tools: each mode offers only its tools among the chat's, never one more, and
// the gate refuses the chat's call to any other, whatever the access mode. Agents keep
// the chat's tools and access.
import Foundation
import Testing
@testable import DuskCore

private func tool(_ id: Int64, _ name: String, _ arguments: String = #"{"text":"x"}"#) -> Command {
    Command(id: id, text: "", server: endpoint, timeout: 10, tool: name, arguments: arguments)
}

/// Every tool the app has, with the skills and agents ones (`general` is always there).
private let library = CatalogLibrary(user: URL.temporaryDirectory.appending(path: "none-\(UUID().uuidString)"))
private let everything = ToolCatalog.standard.with(library: library)

private func offered(_ mode: ChatMode, _ change: (inout Settings) -> Void = { _ in }) -> [String] {
    var settings = Settings(terminalTool: true, mode: mode)
    change(&settings)
    return everything.offered(settings).map(\.name)
}

@Test func eachModeOffersItsToolsInTheChatsOrder() {
    #expect(offered(.main) == everything.names)
    #expect(offered(.plan) == ["read_file", "list_dir", "search_files", "tasks", "web_fetch", "web_search", "image_search",
                               "load_skill"])
    #expect(offered(.orchestrator) == ["tasks", "load_skill", "ask_agent"])
    // Nothing that writes, runs, opens or reaches an MCP server is ever in PLAN or ORCHESTRATOR.
    for mode in [ChatMode.plan, .orchestrator, .team] {
        for name in ["terminal", "write_file", "edit_file", "display_image", "open_url", "srv__tool"] {
            #expect(!mode.allows(name) && !ToolGate.permits(name, in: mode), "\(mode) \(name)")
        }
    }
    #expect(ChatMode.main.allows("srv__tool") && ToolGate.permits("terminal", in: .main))
    #expect(!ChatMode.plan.allows(AskAgentTool.name))
}

@Test func aModeNeverWidensWhatTheChatHas() {
    // Tools switched off on Agent › Tools stay off in every mode.
    for mode in ChatMode.allCases {
        #expect(!offered(mode) { $0.toolsOff = ["read_file", "tasks"] }.contains { ["read_file", "tasks"].contains($0) })
        #expect(offered(mode) { $0.terminalTool = false }.isEmpty)
    }
    // A web tool switched off in Connectors stays off in PLAN.
    #expect(!offered(.plan) { $0.connectors.webFetch = false }.contains("web_fetch"))
    // Without an agent to ask, ORCHESTRATOR has no ask_agent either.
    #expect(!offered(.orchestrator) { $0.catalog.off = library.entries(.agent).map(\.id) }.contains(AskAgentTool.name))
    // An unattended PLAN turn keeps only what reads: no network tool.
    let unattended = everything.specs(Settings(terminalTool: true, mode: .plan), unattended: true).map(\.name)
    #expect(unattended == ["read_file", "list_dir", "search_files", "tasks", "load_skill"])
    // The mode does not loosen the access mode: a network read in PLAN still asks in Manual approve.
    #expect(ToolGate.decide(.network, mode: "ask") == .ask && ToolGate.decide(.network, mode: "", unattended: true) == .refuse)
}

/// A chat whose tools stand for the app's: reading (`read_file`), writing (`write_file`)
/// and the terminal, with the agent `helper` that may use all three.
private struct ModeChat {
    let catalog = CatalogFixture()
    let f: Fixture
    let writes = EchoTool(name: "write_file", access: .write)

    init(mode: ChatMode, access: String? = nil) async throws {
        try catalog.ship(.agent, "helper", skillText("helper", "Helps.", front: "tools: [read_file, write_file, terminal]\n"))
        let tools = ToolCatalog([TerminalTool(), EchoTool(name: "read_file"), writes] + (mode == .team ? [TasksTool()] : [])).with(library: catalog.library)
        f = try await Fixture(tools: tools, catalog: catalog.library)
        try await f.connect()
        let state = try await f.refresh()
        _ = try await f.engine.execute(.context(chat: state.active, policy: Policy(access: access, chatMode: mode)))
    }
}

/// An agent's request carries the agents' own tools.
private func isAgent(_ request: CompletionRequest) -> Bool {
    request.tools.contains { $0.name == MessageParentTool.name }
}

@Test func planRefusesAWriteAndACommandEvenWithFullAccess() async throws {
    let chat = try await ModeChat(mode: .plan, access: "bypass")
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        let read = try await handlers.ask(tool(1, "read_file"))
        let write = try await handlers.ask(tool(2, "write_file"))
        let command = try await handlers.ask(call(3, "rm -rf src"))
        let agent = try await handlers.ask(tool(4, AskAgentTool.name, #"{"task":"task: write it"}"#))
        return [request.tools.map(\.name).joined(separator: ","), read, write, command, agent].joined(separator: "|")
    }
    _ = try await f.engine.execute(.send(text: "plan it"))
    let done = try await f.idle()
    let parts = try #require(done.messages.last?.content).components(separatedBy: "|")
    // No skill is installed, so load_skill is not offered either.
    #expect(parts[0] == "read_file")
    #expect(parts[1] == "echo: x")
    #expect(parts[2].hasPrefix("Refused by Duskcode: write_file is not available in plan mode."))
    #expect(parts[3].hasPrefix("Refused by Duskcode: terminal is not available in plan mode."))
    #expect(parts[4].hasPrefix("Refused by Duskcode: ask_agent is not available in plan mode."))
    #expect(chat.writes.runs.value == 0)
    // Each refusal is a failed step of the chat's activity; nothing waited for the user.
    let steps = done.messages[0].actions
    #expect(steps.map(\.tool) == ["read_file", "write_file", nil, AskAgentTool.name])
    #expect(steps.dropFirst().allSatisfy { $0.report.code == 1 })
}

@Test func orchestratorRefusesCommandsAndItsAgentKeepsTheChatsToolsAndAccess() async throws {
    let chat = try await ModeChat(mode: .orchestrator, access: "ask")
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        guard isAgent(request) else {
            if let letter = request.history.last(where: { $0.role == Message.agent }) {
                return "agent: " + AgentLetter.Read(letter.content).body
            }
            let command = try await handlers.ask(call(1, "ls"))
            let read = try await handlers.ask(tool(2, "read_file"))
            let asked = try await handlers.ask(tool(3, AskAgentTool.name, #"{"agent":"helper","task":"fix it"}"#))
            return [request.tools.map(\.name).joined(separator: ","), command, read, asked].joined(separator: "|")
        }
        // The agent writes: within the chat's tools, and still asked in Manual approve.
        return request.tools.map(\.name).joined(separator: ",") + " " + (try await handlers.ask(tool(101, "write_file")))
    }
    _ = try await f.engine.execute(.send(text: "lead it"))
    let waiting = try await f.command()
    let agent = try #require(try await f.refresh().agents?.first)
    #expect(waiting.id == 101 && waiting.agent == agent.name && waiting.accessClass == .write)
    _ = try await f.engine.execute(.approveTool(id: 101))
    let done = try await f.idle()
    let first = try #require(done.messages.first { $0.role == "assistant" }?.content)
    let parts = first.components(separatedBy: "|")
    #expect(parts[0] == "ask_agent")
    #expect(parts[1].hasPrefix("Refused by Duskcode: terminal is not available in orchestrator mode."))
    #expect(parts[2].hasPrefix("Refused by Duskcode: read_file is not available in orchestrator mode."))
    #expect(parts[3].hasPrefix(agent.name + " (agent helper, thread "))
    #expect(done.messages.last?.content == "agent: terminal,read_file,write_file,message_parent,agent_state echo: x")
    #expect(chat.writes.runs.value == 1)
}

@Test func aNarrowerModeChosenDuringATurnAppliesAtOnce() async throws {
    let chat = try await ModeChat(mode: .main)
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    let gate = Gate()
    f.provider.run { _, handlers in
        try await gate.wait()
        return try await handlers.ask(tool(1, "write_file"))
    }
    _ = try await f.engine.execute(.send(text: "go"))
    let state = try await f.refresh()
    _ = try await f.engine.execute(.context(chat: state.active, policy: Policy(chatMode: .plan)))
    gate.open()
    let done = try await f.idle()
    #expect(done.messages.last?.content.hasPrefix("Refused by Duskcode: write_file is not available in plan mode.") == true)
}

@Test func teamDelegatesOnlyOpenBoardTasks() async throws {
    #expect(offered(.team) == ["read_file", "list_dir", "search_files", "tasks", "load_skill"])
    #expect(everything.teamBoard(Settings(terminalTool: true, mode: .plan)) == nil)
    var disabled = Settings(terminalTool: true, mode: .team)
    disabled.toolsOff = ["ask_agent"]
    #expect(everything.teamBoard(disabled) == nil)
    let chat = try await ModeChat(mode: .team)
    let f = chat.f
    defer { withExtendedLifetime(chat) {} }
    f.provider.run { request, handlers in
        if isAgent(request) {
            return request.history.last?.content.contains("Inspect the project") == true ? "Reviewed" : "Missing task"
        }
        if let letter = request.history.last(where: { $0.role == Message.agent }) {
            return "agent: " + AgentLetter.Read(letter.content).body
        }
        let missing = try await handlers.ask(tool(1, "tasks", #"{"action":"delegate","id":"99"}"#))
        #expect(missing.contains("open task"))
        _ = try await handlers.ask(tool(2, "tasks", #"{"action":"add","task":"Inspect the project","items":["Check status"]}"#))
        return try await handlers.ask(tool(3, "tasks", #"{"action":"delegate","id":"1","agent":"helper"}"#))
    }
    _ = try await f.engine.execute(.send(text: "coordinate"))
    let state = try await f.idle()
    #expect(state.messages.last?.content == "agent: Reviewed")
    #expect(state.agents?.count == 1)
}
