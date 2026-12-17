// Agents in the catalog: the brief (tools within the chat's, the original's notes, its
// own tools), the listing of `ask_agent` and whom each thread may ask. Their runs are in
// Agents/AgentRunTests.swift.
import Foundation
import Testing
@testable import DuskCore

@Test func aBriefKeepsTheAgentWithinTheChatsTools() throws {
    let offered = ["terminal", "read_file", "tasks", "ask_agent", "load_skill"]
    let node = try CatalogNode.parse(skillText(
        "r", front: "tools: [read_file, terminal, ask_agent, web_fetch, load_skill]\nskills: [tdd, off]\n", body: "Review."),
        kind: .agent, name: "r")
    let own = [MessageParentTool.name, AgentStateTool.name]
    let brief = AgentBrief.make(node, master: "Master.", offered: offered, skillsOn: ["tdd"])
    // Ordered as the chat's, nothing the chat lacks, no board, no agents unless it delegates.
    #expect(brief.tools == ["terminal", "read_file", "load_skill"] + own)
    #expect(brief.prompt == "Review." && brief.agent == "r")
    #expect(brief.notes == [AgentBrief.leaf + "\n\n" + AgentBrief.rules, brief.notes[1]])
    #expect(brief.notes[1].contains("tdd.") && !brief.notes[1].contains("off"))
    // One that may ask keeps the tool; its links get the words on whom it asks.
    let asking = AgentBrief.make(node, master: "", offered: offered, skillsOn: [], delegates: true)
    #expect(asking.tools == ["terminal", "read_file", "ask_agent", "load_skill"] + own)
    #expect(asking.notes == [AgentBrief.leaf + "\n\n" + AgentBrief.rules])
    let linked = try CatalogNode.parse(skillText("l", front: "links: [scout]\n", body: "Lead."), kind: .agent, name: "l")
    #expect(AgentBrief.make(linked, master: "", offered: offered, skillsOn: [], delegates: true).notes
        == [AgentBrief.links + "\n\n" + AgentBrief.rules])

    // No list: every tool the chat has, except the board; asks only when it delegates.
    let general = AgentBrief.make(nil, master: "Master.", offered: offered, skillsOn: [])
    #expect(general.tools == ["terminal", "read_file", "load_skill"] + own && general.prompt == "Master.")
    #expect(general.agent == AgentBrief.general && general.notes == [AgentBrief.rules])
    #expect(AgentBrief.make(nil, master: "", offered: offered, skillsOn: [], delegates: true).tools.contains("ask_agent"))

    // Skills are pointed to only when the agent can load them.
    let noLoader = AgentBrief.make(node, master: "", offered: ["read_file"], skillsOn: ["tdd"])
    #expect(noLoader.tools == ["read_file"] + own && noLoader.notes.count == 1)
    #expect(AgentBrief.make(node, master: "", offered: [], skillsOn: []).tools == own)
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

@Test func anAgentAsksItsLinksAndGeneralOnlyWithoutAToolList() throws {
    let f = CatalogFixture()
    try f.ship(.agent, "scout", skillText("scout"))
    try f.ship(.agent, "lead", skillText("lead", front: "links: [scout]\n"))
    try f.ship(.agent, "tight", skillText("tight", front: "links: [scout]\ntools: [read_file]\n"))
    let library = f.library
    let catalog = CatalogSettings.default
    func node(_ name: String) throws -> CatalogNode {
        try #require(library.enabled(.agent, catalog).first { $0.name == name })
    }
    #expect(AskAgentTool.reachable(library, catalog, asker: try node("lead")).map(\.name) == ["general", "scout"])
    #expect(AskAgentTool.reachable(library, catalog, asker: try node("tight")).map(\.name) == ["scout"])
    #expect(AskAgentTool.reachable(library, catalog, asker: try node("scout")).map(\.name) == ["general"])
}

@Test func askAgentChecksItsArguments() throws {
    let tool = AskAgentTool(library: CatalogFixture().library)
    func ask(_ raw: String) throws -> AgentAsk { try AskAgentTool.ask(try ToolCall.parse(raw, for: tool).arguments) }
    #expect(try ask(#"{"task":"look","agent":" ","thread":"Fable-3a","effort":"high"}"#)
        == AgentAsk(agent: nil, task: "look", thread: "Fable-3a", effort: "high"))
    #expect(throws: ToolFailure.self) { try ask(#"{"task":"  "}"#) }
    #expect(throws: ToolFailure.self) { try ask(#"{"task":"x","effort":"huge"}"#) }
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
