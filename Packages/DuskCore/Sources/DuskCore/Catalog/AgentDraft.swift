// An agent the user writes in Settings › Agent › Agents: a name, a description, a system
// prompt and the tools it may use, checked against tighter caps than an imported AGENT.md
// and written as one (`markdown`), so it is stored, sealed and read exactly like an
// imported agent (`CatalogLibrary`, `CatalogSettings`). Only the user writes one, through
// the app: no tool of the model creates or changes an agent or a mode, so text the model
// read cannot plant standing instructions (CWE-94, CWE-912).
import Foundation

public struct AgentDraft: Sendable, Equatable {
    /// The folder's name and the name `ask_agent` takes.
    public var name: String
    /// What the model reads in `ask_agent`'s list to choose the agent. One line.
    public var description: String
    /// The agent's system prompt.
    public var prompt: String
    /// The tools it may use, always within the asking chat's; nil gives it every one.
    public var tools: [String]?
    /// Front matter the form does not show, kept as it was when an agent is edited.
    public var skills: [String] = []
    public var links: [String] = []
    public var tags: [String] = []
    public var source: String?
    public var entry = true
    /// Lines of front matter keys the app does not know (`license`, `model`…), written
    /// back as they were when an agent is saved (`Engine.updateAgent` fills them).
    var kept: [String] = []
    /// The front matter keys the draft writes itself.
    static let keys: Set<String> = ["name", "description", "tools", "skills", "links", "tags", "source", "entry"]

    public static let maxName = 40
    public static let maxDescription = 500
    public static let maxPrompt = 20_000
    /// The most tools an agent names.
    static let maxTools = 64

    public init(name: String = "", description: String = "", prompt: String = "", tools: [String]? = nil) {
        self.name = name
        self.description = description
        self.prompt = prompt
        self.tools = tools
    }

    /// The draft of an existing agent, to edit or to copy.
    public init(_ node: CatalogNode) {
        self.init(name: node.name, description: node.description, prompt: node.body, tools: node.tools)
        (skills, links, tags, source, entry) = (node.skills, node.links, node.tags, node.source, node.entry)
    }

    /// A copy under the first free name of `name-copy`, `name-copy-2`… that fits the cap.
    public func copy(taken: Set<String>) -> AgentDraft {
        var copy = self
        copy.kept = []
        let stem = String(name.prefix(Self.maxName - 8))
        copy.name = (1...).lazy.map { $0 == 1 ? "\(stem)-copy" : "\(stem)-copy-\($0)" }.first { !taken.contains($0) } ?? stem
        return copy
    }

    /// Check every field: `dusk.agent_…` for one out of its rules. Tool names are checked
    /// for their form only; at run time the agent gets those the asking chat has.
    public func validate() throws {
        guard CatalogNode.validName(name), name.count <= Self.maxName, name != CatalogNode.generalAgent else {
            throw DuskError.agentName
        }
        guard !description.isBlank, description.count <= Self.maxDescription,
              !description.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw DuskError.agentDescription
        }
        guard !prompt.isBlank, prompt.count <= Self.maxPrompt else { throw DuskError.agentPrompt }
        if let tools {
            guard tools.count <= Self.maxTools, Set(tools).count == tools.count, tools.allSatisfy(CatalogNode.isToolName) else {
                throw DuskError.agentTools
            }
        }
    }

    /// The tools of `catalog` an agent may be given in the form: every one but those no
    /// agent gets (`ask_agent`, the board).
    public static func offered(_ catalog: ToolCatalog) -> [String] {
        catalog.names.filter { !AgentBrief.withheld.contains($0) }
    }

    /// The AGENT.md that holds the draft. The description goes single-quoted, so no text
    /// of it can end the line or start another key.
    public var markdown: String {
        var front = ["name: \(name)", "description: " + Self.quoted(description)]
        if let tools { front.append("tools: [" + tools.joined(separator: ", ") + "]") }
        if !skills.isEmpty { front.append("skills: [" + skills.joined(separator: ", ") + "]") }
        if !links.isEmpty { front.append("links: [" + links.joined(separator: ", ") + "]") }
        if !tags.isEmpty { front.append("tags: [" + tags.map(Self.quoted).joined(separator: ", ") + "]") }
        if let source { front.append("source: " + Self.quoted(source)) }
        if !entry { front.append("entry: false") }
        front += kept
        return "---\n" + front.joined(separator: "\n") + "\n---\n" + prompt.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func quoted(_ text: String) -> String {
        let line = String(String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
        return "'" + line.replacingOccurrences(of: "'", with: "''") + "'"
    }
}
