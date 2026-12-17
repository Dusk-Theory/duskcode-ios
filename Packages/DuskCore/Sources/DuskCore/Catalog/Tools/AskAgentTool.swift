// `ask_agent` (the original's tools/agents/ask_agent.rs): hands a task to another agent,
// which works in a thread of its own under the asking one, with its own system prompt,
// context and tools, in the background: the call returns at once with the name the agent
// got. Asking the same agent again (`thread`) sends it more while it works, or starts it
// again once it answered. The agent writes back with `message_parent`, and its final answer
// comes back on its own; every message arrives between the reader's steps
// (`Engine+Agents.swift`).
//
// A chat may ask the entry agents; an agent may ask the agents it links to. Any thread may
// ask the general agent, unless it is an agent limited to some tools. Depth is bounded
// (`AgentBook.maxDepth`), so agents cannot hand work down forever.
import Foundation

/// One `ask_agent` call, checked.
public struct AgentAsk: Sendable, Equatable {
    /// The catalog agent; nil for `general`, or for the one `thread` works as.
    public var agent: String?
    public var task: String
    /// The name or id of an agent asked before, to write to it again.
    public var thread: String?
    /// The `reasoning_effort` it thinks with from now on; nil keeps what it had.
    public var effort: String?

    public init(agent: String? = nil, task: String, thread: String? = nil, effort: String? = nil) {
        self.agent = agent
        self.task = task
        self.thread = thread
        self.effort = effort
    }
}

/// What the engine lends `ask_agent`: hand the work to an agent and return what the asker
/// reads at once.
public struct AgentRunner: Sendable {
    public var ask: @Sendable (AgentAsk) async throws -> String

    public init(ask: @escaping @Sendable (AgentAsk) async throws -> String) {
        self.ask = ask
    }

    /// No agents (tests of other tools, a context outside a turn).
    public static let none = AgentRunner { _ in throw ToolFailure("agents are not available here") }
}

public struct AskAgentTool: AgentTool {
    public static let name = "ask_agent"
    /// Each agent listed costs tokens in every request.
    static let maxListed = 40
    static let maxListedCharacters = 300
    static let maxTask = 64 * 1024
    /// The efforts an agent may be asked to think with.
    static let efforts = ["minimal", "low", "medium", "high", "xhigh", "max"]

    let library: CatalogLibrary

    public init(library: CatalogLibrary) {
        self.library = library
    }

    public var name: String { Self.name }
    /// The call itself touches nothing: each call the agent makes goes through the gate as
    /// the chat's would, so a write still asks in Manual approve.
    public var access: ToolAccess { .read }
    public var description: String { description(for: Settings()) }

    public func description(for settings: Settings) -> String {
        Self.description(listing: Self.reachable(library, settings.catalog))
    }

    /// The words for a thread that may ask `agents`.
    static func description(listing agents: [CatalogNode]) -> String {
        "Give a task to a subagent, or send more to one at work. It works in its own thread with its own context and "
            + "tools, in the background, so a long search or a self-contained part of the work does not fill this "
            + "conversation, and several can work at once. It sees nothing of this conversation, so describe the task "
            + "fully. Leave out `agent` for \(AgentBrief.general). The call returns at once with the name the agent got, "
            + "such as Fable-3a: use it for the agent, with the user too. What the agent writes and its final answer "
            + "arrive later as messages from that name. Pass the name as `thread` to write to the same agent again; end "
            + "your turn when there is nothing else to do until it answers. A brief gives the goal, the relevant paths, "
            + "what is already known and what to report. Use agents for large searches, independent review and parts "
            + "that would fill this context; do small things yourself. Pick `effort` by the work: high or above for hard "
            + "design, debugging or review, low for lookups and plain edits.\nAgents:\n" + listing(agents)
    }

    public var schema: ToolSchema {
        ToolSchema([
            .init("agent", .string(maxBytes: 64), about: "Agent name, as listed; \(AgentBrief.general) when left out."),
            .init("task", .string(maxBytes: Self.maxTask), required: true, about: "Everything the agent needs."),
            CallDescription.field,
            .init("thread", .string(maxBytes: 128), about: "The name of an agent asked before, such as Fable-3a, or its "
                + "thread, to write to it again."),
            .init("effort", .choice(Self.efforts), about: "How hard the agent reasons: low for lookups and plain edits, "
                + "medium when left out, high or above for hard design, debugging or review. It keeps the level until "
                + "asked with another; a model that cannot reason ignores it."),
        ])
    }

    public func isOffered(_ settings: Settings) -> Bool {
        !Self.reachable(library, settings.catalog).isEmpty
    }

    public func summary(_ arguments: ToolArguments) -> String {
        let task = arguments.string("task")?.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let who = arguments.string("thread") ?? arguments.string("agent") ?? AgentBrief.general
        return "Ask \(who): \(task.prefix(120))"
    }

    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        ToolOutput(text: try await context.agents.ask(try Self.ask(arguments)))
    }

    /// The call's arguments, checked.
    static func ask(_ arguments: ToolArguments) throws -> AgentAsk {
        let task = arguments.string("task") ?? ""
        guard !task.isBlank else { throw ToolFailure("task is empty") }
        let agent = arguments.string("agent").flatMap { $0.isBlank ? nil : $0 }
        let thread = arguments.string("thread").flatMap { $0.isBlank ? nil : $0 }
        return AgentAsk(agent: agent, task: task, thread: thread, effort: arguments.string("effort"))
    }

    /// The agents a chat may ask: the entry agents that are on, `general` first.
    public static func reachable(_ library: CatalogLibrary, _ catalog: CatalogSettings) -> [CatalogNode] {
        library.enabled(.agent, catalog).filter(\.entry)
    }

    /// The agents agent `asker` may ask: those it links to that are on, and `general` unless
    /// the asker is limited to some tools, which `general` would give it all.
    static func reachable(_ library: CatalogLibrary, _ catalog: CatalogSettings, asker: CatalogNode) -> [CatalogNode] {
        library.enabled(.agent, catalog).filter {
            ($0.name == AgentBrief.general && asker.tools == nil) || asker.links.contains($0.name)
        }
    }

    static func listing(_ agents: [CatalogNode]) -> String {
        var lines = agents.prefix(maxListed).map { "- \($0.name): \($0.description.prefix(maxListedCharacters))" }
        if agents.count > maxListed { lines.append("(\(agents.count - maxListed) more not listed)") }
        return lines.joined(separator: "\n")
    }
}
