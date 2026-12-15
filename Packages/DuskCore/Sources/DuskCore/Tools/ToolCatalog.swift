// Every tool the agent can have, and which of them a turn offers.
import Foundation

/// The tools, in the order the model and Agent › Tools see them.
///
/// A turn offers the enabled ones: none while the "Allow tools" switch
/// (`Settings.terminalTool`, the name Android kept) is off or the chat's mode has no tools,
/// else every tool not named in `Settings.toolsOff` that its own settings allow
/// (`AgentTool.isOffered`).
public struct ToolCatalog: Sendable {
    public let tools: [any AgentTool]

    /// - Precondition: names are unique and plain (`[a-z][a-z0-9_]*`, at most 64).
    public init(_ tools: [any AgentTool]) {
        precondition(Set(tools.map(\.name)).count == tools.count, "tool names must be unique")
        precondition(tools.allSatisfy { Self.isName($0.name) }, "tool names are snake_case")
        self.tools = tools
    }

    /// The app's tools. A new tool is one line here (see `AgentTool`).
    public static let standard = ToolCatalog([
        TerminalTool(),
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
        tools.first { $0.name == name }
    }

    /// The tools a turn with `settings` offers.
    public func offered(_ settings: Settings) -> [any AgentTool] {
        guard settings.terminalTool else { return [] }
        return tools.filter { !settings.toolsOff.contains($0.name) && $0.isOffered(settings) }
    }

    public func specs(_ settings: Settings) -> [ToolSpec] {
        offered(settings).map { ToolSpec(name: $0.name, description: $0.description(for: settings), schema: $0.schema) }
    }

    /// The `tools` array as compact JSON, for token estimates; "" when nothing is offered.
    public func json(_ settings: Settings) -> String {
        let specs = specs(settings)
        return specs.isEmpty ? "" : JSON.string(specs.map(\.value))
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
/// the app runs in the chat's shell under `CommandPolicy` (access modes, a-Shell routing,
/// the app-data guard), exactly as before the registry.
public struct TerminalTool: AgentTool {
    public static let name = "terminal"

    public init() {}

    public var name: String { Self.name }
    public var access: ToolAccess { .shell }
    public var schema: ToolSchema { ToolSchema([.init("command", .string(maxBytes: Limits.command), required: true)]) }
    public var description: String { description(termux: false) }

    public func description(for settings: Settings) -> String { description(termux: settings.termux) }

    public func description(termux: Bool) -> String {
        let environment = termux
            ? "a-Shell in the selected working directory"
            : "the built-in iOS shell in the selected working directory"
        return "Run one noninteractive command in \(environment). Multiple calls execute in order, each in a fresh shell. "
            + "The app handles permissions. Use relative paths and do not request secrets."
    }

    public func summary(_ arguments: ToolArguments) -> String { arguments.string("command") ?? "" }

    /// Never called: the engine hands terminal calls to the app.
    public func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        throw ToolFailure("the terminal runs in the app")
    }
}

extension ToolSpec {
    /// The terminal as a request without a catalog offers it.
    public static func terminal(termux: Bool) -> ToolSpec {
        let tool = TerminalTool()
        return ToolSpec(name: tool.name, description: tool.description(termux: termux), schema: tool.schema)
    }
}
