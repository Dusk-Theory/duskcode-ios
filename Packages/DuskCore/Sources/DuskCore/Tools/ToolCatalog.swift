// Every tool the agent can have, and which of them a turn offers.
import Foundation

/// Tools that come and go while the app runs (the MCP servers' tools): the catalog asks
/// for them at every turn. Their names contain "__", which no built-in tool's name does.
public protocol ToolSource: Sendable {
    /// The tools a turn with `settings` offers, already filtered by the source's switches.
    func tools(_ settings: Settings) -> [any AgentTool]
    /// A tool the source offered under `name`, whatever the settings say now.
    func tool(named name: String) -> (any AgentTool)?
    /// Called before a turn builds its tool list: fetch what is missing, within a deadline.
    func prepare(_ settings: Settings, services: ToolServices) async
}

/// The tools, in the order the model and Agent › Tools see them.
///
/// A turn offers the enabled ones: none while the "Allow tools" switch
/// (`Settings.terminalTool`, the name Android kept) is off or the chat's mode has no tools,
/// else every tool not named in `Settings.toolsOff` that its own settings allow
/// (`AgentTool.isOffered`), then what the `source` offers; of these, only those the mode
/// (`Settings.mode`) keeps. A mode never adds a tool.
public struct ToolCatalog: Sendable {
    public let tools: [any AgentTool]
    /// The dynamic tools (MCP); nil offers none.
    public let source: (any ToolSource)?

    /// - Precondition: names are unique and plain (`[a-z][a-z0-9_]*`, at most 64).
    public init(_ tools: [any AgentTool], source: (any ToolSource)? = nil) {
        precondition(Set(tools.map(\.name)).count == tools.count, "tool names must be unique")
        precondition(tools.allSatisfy { Self.isName($0.name) && !$0.name.contains("__") }, "tool names are snake_case")
        self.tools = tools
        self.source = source
    }

    /// The same tools with the skills and agents tools of `library` after them, unless
    /// already there.
    public func with(library: CatalogLibrary) -> ToolCatalog {
        let more: [any AgentTool] = [LoadSkillTool(library: library), AskAgentTool(library: library)]
            .filter { tool in !names.contains(tool.name) }
        return ToolCatalog(tools + more, source: source)
    }

    /// The same tools with `source` for the dynamic ones.
    public func with(source: any ToolSource) -> ToolCatalog {
        ToolCatalog(tools, source: source)
    }

    /// The app's tools. A new tool is one line here (see `AgentTool`).
    public static let standard = ToolCatalog([
        TerminalTool(),
        JobsTool(),
        ReadFileTool(),
        ListDirTool(),
        SearchFilesTool(),
        EditFileTool(),
        WriteFileTool(),
        TasksTool(),
        WebTool.fetch,
        WebTool.search,
        WebTool.imageSearch,
        WebTool.displayImage,
        WebTool.openURL,
    ])

    public var names: [String] { tools.map(\.name) }

    public func tool(named name: String) -> (any AgentTool)? {
        tools.first { $0.name == name } ?? (name.contains("__") ? source?.tool(named: name) : nil)
    }

    /// Only TEAM's lead can delegate from the board. Respect both tool switches.
    func teamBoard(_ settings: Settings) -> TasksTool? {
        guard settings.mode == .team, settings.terminalTool,
              !settings.toolsOff.contains(AskAgentTool.name), !settings.toolsOff.contains(TasksTool.name),
              let ask = tool(named: AskAgentTool.name) as? AskAgentTool, ask.isOffered(settings) else { return nil }
        return TasksTool(roles: AskAgentTool.listing(AskAgentTool.reachable(ask.library, settings.catalog)))
    }

    /// Where an offered tool comes from, for the context ring (`Usage.tools`, `Usage.mcp`).
    public enum Origin: Sendable {
        case builtIn
        case source
    }

    /// The tools a turn with `settings` offers; `origin` nil gives both kinds.
    public func offered(_ settings: Settings, origin: Origin? = nil) -> [any AgentTool] {
        guard settings.terminalTool else { return [] }
        var offered: [any AgentTool] = []
        if origin != .source {
            offered = tools.filter { !settings.toolsOff.contains($0.name) && $0.isOffered(settings) }
                .filter { settings.mode.allows($0.name) }
            if let index = offered.firstIndex(where: { $0 is TasksTool }), let board = teamBoard(settings) {
                offered[index] = board
            }
        }
        if origin != .builtIn, let source {
            var seen = Set(offered.map(\.name))
            offered += source.tools(settings)
                .filter { Self.isName($0.name) && settings.mode.allows($0.name) && seen.insert($0.name).inserted }
        }
        return offered
    }

    /// The tools of a turn; an unattended one gets only those `ToolGate` lets run without
    /// anyone there in the chat's access `mode`: outside Full access never a source's (MCP
    /// tools are `.network`).
    public func specs(_ settings: Settings, origin: Origin? = nil, unattended: Bool = false, mode: String = "") -> [ToolSpec] {
        offered(settings, origin: origin)
            .filter { !unattended || ToolGate.decide($0.access, mode: mode, unattended: true) == .allow }
            .map { offered in
                let tool: any AgentTool = unattended && offered is TasksTool ? TasksTool() : offered
                return ToolSpec(name: tool.name, description: tool.description(for: settings), schema: tool.schema)
            }
    }

    /// The `tools` array as compact JSON, for token estimates; "" when nothing is offered.
    public func json(_ settings: Settings, origin: Origin? = nil) -> String {
        let specs = specs(settings, origin: origin)
        return specs.isEmpty ? "" : JSON.string(specs.map(\.value))
    }

    /// Let the source fetch what a turn with `settings` will offer.
    public func prepare(_ settings: Settings, services: ToolServices) async {
        guard settings.terminalTool, let source else { return }
        await source.prepare(settings, services: services)
    }

    static func isName(_ name: String) -> Bool {
        guard let first = name.utf8.first, (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(first), name.utf8.count <= 64 else {
            return false
        }
        return name.utf8.allSatisfy {
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || $0 == UInt8(ascii: "_")
        }
    }
}

/// The `terminal` tool. Only its words and schema live here: its calls stay `Command`s that
/// the app runs in the built-in shell under `CommandPolicy` (access modes, the app-data
/// guard), exactly as before the registry.
public struct TerminalTool: AgentTool {
    public static let name = "terminal"

    public init() {}

    public var name: String { Self.name }
    public var access: ToolAccess { .shell }
    public var schema: ToolSchema {
        ToolSchema([
            .init("command", .string(maxBytes: Limits.command), required: true), CallDescription.terminalField,
            .init("name", .string(maxBytes: 1024), about: "With background=true, required: what the job does in 2-6 "
                + "words, such as \"Run the test suite\". The user's list of jobs shows it."),
            .init("background", .boolean, about: "Return immediately and deliver completion to this agent "
                + "automatically. Defaults to false."),
        ])
    }
    public var description: String {
        "Run one noninteractive command in the built-in iOS shell in the selected working directory. "
            + "Multiple calls execute in order, each in a fresh shell. "
            + "The app handles permissions. Full-screen programs (vim, less, top) do not run: use cat, sed or grep. "
            + "Nothing reads the keyboard: give ssh a remote command (ssh host 'cmd', scp, sftp -b), and when "
            + "the user gives you a password or key in chat, use it (sshpass -p PASSWORD ssh ..., or SSHPASS=...). "
            + "Set background=true with a name (2-6 words saying what it does, such as \"Run the test suite\") to "
            + "start a long command and continue immediately. Returns job_id after spawn; the result joins this agent "
            + "automatically at a safe boundary, even after this turn ends. Jobs survive turn cancellation; use "
            + "jobs(action=cancel) to stop one. At most 8 jobs per chat and 64 in the app; commands are limited to "
            + "16 KiB. Incomplete jobs are never restarted after application restart."
    }

    /// Whether a call's arguments JSON asks for the background, and the name it gives.
    static func background(_ arguments: String) -> (background: Bool, name: String?) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any] else {
            return (false, nil)
        }
        return (object["background"] as? Bool ?? false, object["name"] as? String)
    }

    public func summary(_ arguments: ToolArguments) -> String { arguments.string("command") ?? "" }

    /// Never called: the engine hands terminal calls to the app.
    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        throw ToolFailure("the terminal runs in the app")
    }
}

extension ToolSpec {
    /// The terminal as a request without a catalog offers it.
    public static func terminal() -> ToolSpec {
        let tool = TerminalTool()
        return ToolSpec(name: tool.name, description: tool.description, schema: tool.schema)
    }
}
