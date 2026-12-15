// What a tool of the agent is: its name, words and schema for the model, the access class
// the gate decides by, and what one run gives back.
import Foundation

/// What a tool may touch. The class decides whether the user is asked first (`ToolGate`).
public enum ToolAccess: String, Codable, Sendable, CaseIterable {
    /// Reads the chat's folders or keeps the chat's own records (the task board). Never asks.
    case read
    /// Changes files in the project or the chat's folder.
    case write
    /// Reaches the network.
    case network
    /// Runs shell commands: the terminal, whose every command `CommandPolicy` decides.
    case shell
}

/// A tool the model can call.
///
/// **Adding a tool is one type and one line.**
/// 1. Write `struct MyTool: AgentTool` in the folder of its domain: a unique snake_case
///    `name` (`[a-z][a-z0-9_]*`, at most 64 characters), a `description` telling the model
///    when to use it, the `schema` of its arguments (every field with a cap), its `access`
///    class, a one-line `summary` of a call and `run`.
/// 2. Add `MyTool()` to `ToolCatalog.standard` (pass what it needs through its `init`).
///
/// Everything else is shared: the provider offers the tool, `ToolCall.parse` rejects
/// unknown fields and oversize values before `run` sees them, `ToolGate` asks the user for
/// anything but `.read` in Manual approve, the engine records a step with the summary and
/// shows its diff, and Agent › Tools gets a switch for it.
///
/// Rules for `run`: read arguments only through `ToolArguments`; touch files only through
/// `context.scope` (no other path ever); throw `ToolFailure` with words for the model when
/// the call cannot be done (they become the tool's output, the turn goes on); never put
/// secrets or file contents in logs. `run` is called off the engine's actor and may be
/// cancelled with the turn.
public protocol AgentTool: Sendable {
    var name: String { get }
    /// What the model reads about the tool.
    var description: String { get }
    var schema: ToolSchema { get }
    var access: ToolAccess { get }
    /// The description for the turn's settings; most tools return `description`.
    func description(for settings: Settings) -> String
    /// Whether a turn with `settings` offers the tool besides the switches on Agent › Tools
    /// (the web tools follow Settings › Connectors). Most tools return true.
    func isOffered(_ settings: Settings) -> Bool
    /// One line for the step row and the approval dialog, e.g. "Edit src/app.swift".
    func summary(_ arguments: ToolArguments) -> String
    /// Do the call. Throws `ToolFailure` for anything the model should read and correct.
    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput
}

extension AgentTool {
    public func description(for settings: Settings) -> String { description }
    public func isOffered(_ settings: Settings) -> Bool { true }
}

/// What one run gave: the text the model reads, for a tool that changed files the diff
/// the step shows, and for `display_image` the id of the card it stored.
public struct ToolOutput: Sendable, Equatable {
    public var text: String
    public var changes: Changes?
    public var image: String?

    public init(text: String, changes: Changes? = nil, image: String? = nil) {
        self.text = text
        self.changes = changes
        self.image = image
    }
}

/// A call the tool refused or could not do. `message` is for the model: say what was
/// wrong and what to do instead. It never names anything outside the chat's folders.
public struct ToolFailure: Error, Sendable, Equatable {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }
}
