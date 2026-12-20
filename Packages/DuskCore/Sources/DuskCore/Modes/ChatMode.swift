// The modes a chat runs in (the original's catalog/prompts/modes.rs, including the board-led iOS TEAM mode): MAIN
// does the work itself, PLAN only reads and plans, ORCHESTRATOR hands the work to agents
// it asks one at a time. A mode is a prompt (`ModePrompts`) and a set of tools. The set
// only ever narrows what the chat already has: the switches of Agent › Tools, the access
// mode and an unattended run still apply on top of it, and the gate refuses a call
// outside it (`ToolGate.permits`), so hiding a tool from the model is not the only fence.
// Agents asked with `ask_agent` keep their own tools (`AgentBrief`); the mode is the chat's.
import Foundation

public enum ChatMode: String, Codable, CodingKeyRepresentable, Sendable, CaseIterable, Identifiable {
    case main
    case plan
    case orchestrator
    case team

    public var id: String { rawValue }

    /// The tools the mode keeps among those the chat is offered; nil keeps every one.
    public var tools: Set<String>? {
        switch self {
        case .main: nil
        case .plan: Self.planTools
        case .orchestrator: Self.orchestratorTools
        case .team: ["read_file", "list_dir", "search_files", LoadSkillTool.name, TasksTool.name]
        }
    }

    /// Whether a tool named `name` is within the mode.
    public func allows(_ name: String) -> Bool {
        tools?.contains(name) ?? true
    }

    /// What PLAN can do: read the project and the web, load skills and write the plan on
    /// the board. Nothing that writes, runs a command, opens a link or starts an agent;
    /// no MCP tool, since what a server's tool does is not known here.
    static let planTools: Set<String> = [
        "read_file", "list_dir", "search_files", "web_fetch", "web_search", "image_search",
        LoadSkillTool.name, TasksTool.name,
    ]

    /// What ORCHESTRATOR can do: hand work out and keep track of it. It reads nothing
    /// itself, so its agents' reports are all it knows.
    static let orchestratorTools: Set<String> = [AskAgentTool.name, LoadSkillTool.name, TasksTool.name]

    /// A stored value this version does not know reads as MAIN, the default, so a record
    /// written by a later version still opens.
    public init(from decoder: Decoder) throws {
        self = ChatMode(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .main
    }
}

extension Policy {
    /// The mode the chat runs in: its own choice, else `fallback` (the default of
    /// Settings › Agent › Modes). A chat that chose the old built-in prompt mode "plan"
    /// (tools off) and no mode since is in PLAN, which keeps its reading tools.
    public func effectiveMode(default fallback: ChatMode) -> ChatMode {
        chatMode ?? (mode == ChatMode.plan.rawValue ? .plan : fallback)
    }
}
