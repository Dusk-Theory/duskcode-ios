import Foundation

/// A tool call the turn is waiting on: a terminal command the app runs, or a native tool
/// call (`tool` set) that waits for the user to allow it (`ToolGate`).
/// For the terminal `text` is the command; for a native tool it is the call's one-line
/// summary and `arguments` the checked arguments JSON. `id` is unique per process; `server` is the endpoint that asked; `timeout` is seconds;
/// `root` is the project path and `message` the user message of the turn (both filled by the
/// engine); `step` counts commands in the turn from 1; `position`/`batch` place it inside
/// one assistant reply with several tool calls.
public struct Command: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var text: String
    public var server: String
    public var timeout: Int
    public var root: String
    public var message: Int64
    public var step: Int64
    public var position: Int
    public var batch: Int
    /// The access mode the turn's chat chose (`Policy.access`), read by the engine just
    /// before the command is shown; nil follows the global default.
    public var access: String?
    /// The native tool called; nil for the terminal.
    public var tool: String?
    /// The arguments JSON of a native tool call, as the model sent it (already checked).
    public var arguments: String?
    /// The access class of a native tool (`ToolGate` decides by it); nil for the terminal.
    public var accessClass: ToolAccess?
    /// The turn runs unattended (a schedule or a shortcut started it): the app refuses the
    /// command instead of running it or asking, in every mode (D23). Filled by the engine.
    public var unattended: Bool
    /// The agent (`ask_agent`) that made the call; nil for the chat's own calls. Filled by
    /// the engine, shown with the call; the call is decided exactly as the chat's would be.
    public var agent: String?
    /// What the call does in the model's words (`CallDescription`), tidied; nil without one.
    public var description: String?
    /// The text the model wrote in its reply before this call, set on the first call of a
    /// reply that has text: the interim note the transcript shows above the call's group.
    public var note: String?
    /// A terminal command the model asked to run in the background (`background=true`): the
    /// app starts it as a job and answers with its id at once.
    public var background: Bool
    /// The job's name: as the model gave it, checked by the engine before the command shows.
    public var name: String?

    public init(id: Int64, text: String, server: String, timeout: Int, root: String = "",
                message: Int64 = 0, step: Int64 = 1, position: Int = 1, batch: Int = 1, access: String? = nil,
                tool: String? = nil, arguments: String? = nil, accessClass: ToolAccess? = nil, unattended: Bool = false,
                agent: String? = nil, description: String? = nil, note: String? = nil, background: Bool = false,
                name: String? = nil) {
        self.id = id
        self.text = text
        self.server = server
        self.timeout = timeout
        self.root = root
        self.message = message
        self.step = step
        self.position = position
        self.batch = batch
        self.access = access
        self.tool = tool
        self.arguments = arguments
        self.accessClass = accessClass
        self.unattended = unattended
        self.agent = agent
        self.description = description
        self.note = note
        self.background = background
        self.name = name
    }

    /// A terminal command, run by the app's shell.
    public var isTerminal: Bool { tool == nil || tool == TerminalTool.name }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        server = try c.decode(String.self, forKey: .server)
        timeout = try c.decode(Int.self, forKey: .timeout)
        root = try c.decodeIfPresent(String.self, forKey: .root) ?? ""
        message = try c.decodeIfPresent(Int64.self, forKey: .message) ?? 0
        step = try c.decodeIfPresent(Int64.self, forKey: .step) ?? 1
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 1
        batch = try c.decodeIfPresent(Int.self, forKey: .batch) ?? 1
        access = try c.decodeIfPresent(String.self, forKey: .access)
        tool = try c.decodeIfPresent(String.self, forKey: .tool)
        arguments = try c.decodeIfPresent(String.self, forKey: .arguments)
        accessClass = try c.decodeIfPresent(ToolAccess.self, forKey: .accessClass)
        unattended = try c.decodeIfPresent(Bool.self, forKey: .unattended) ?? false
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        background = try c.decodeIfPresent(Bool.self, forKey: .background) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }
}
