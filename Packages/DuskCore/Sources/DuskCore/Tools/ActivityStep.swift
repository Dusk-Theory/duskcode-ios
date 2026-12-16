import Foundation

/// What the app measured around one command. `elapsed` is milliseconds, `code` the exit code
/// (nil when the command did not finish), `changes` the project diff (nil without a project).
public struct Report: Codable, Sendable, Equatable {
    public var elapsed: Int64
    public var code: Int?
    public var changes: Changes?

    public init(elapsed: Int64 = 0, code: Int? = nil, changes: Changes? = nil) {
        self.elapsed = elapsed
        self.code = code
        self.changes = changes
    }
}

/// A finished (or stopped) tool step stored with the user message that started the turn.
/// `output` is capped at 4096 characters by the engine. `description` and `note` are
/// iOS-only keys, missing in rows written before them (`TurnParts` reads such a turn as
/// one group of steps). Android's rows have no `tool` and
/// `arguments` and decode as terminal steps; a native tool's step has `tool` set,
/// `command` holding its summary line and `arguments` its (capped) arguments JSON. Older
/// rows also carry `termux` (which shell ran the command); it is ignored.
public struct ActivityStep: Codable, Sendable, Equatable {
    public var command: String
    public var path: String
    public var output: String
    public var stopped: Bool
    public var report: Report
    /// The native tool; nil for a terminal command.
    public var tool: String?
    public var arguments: String?
    /// The image card the step showed (`display_image`): its id in the chat's session
    /// folder (`ImageStore`). iOS-only key.
    public var image: String?
    /// The agent (`ask_agent`) whose call this was; nil for the chat's own. iOS-only key.
    public var agent: String?
    /// What the call did in the model's words (`CallDescription`), tidied.
    public var description: String?
    /// The text the model wrote before this call in the same reply (`Command.note`): it
    /// opens a new group of steps in the transcript.
    public var note: String?

    public init(command: String, path: String, output: String, stopped: Bool, report: Report = Report(),
                tool: String? = nil, arguments: String? = nil, image: String? = nil, agent: String? = nil,
                description: String? = nil, note: String? = nil) {
        self.command = command
        self.path = path
        self.output = output
        self.stopped = stopped
        self.report = report
        self.tool = tool
        self.arguments = arguments
        self.image = image
        self.agent = agent
        self.description = description
        self.note = note
    }

    /// The step of `command` with what came of it. Output and arguments are capped at
    /// `maxText` characters: the transcript is not an archive of file contents.
    public init(_ command: Command, output: String, stopped: Bool = false, report: Report = Report(), image: String? = nil) {
        self.init(command: command.text, path: command.root,
                  output: Self.capped(output), stopped: stopped, report: report,
                  tool: command.isTerminal ? nil : command.tool, arguments: command.arguments.map(Self.capped),
                  image: image, agent: command.agent, description: command.description,
                  note: command.note.map { String(String.UnicodeScalarView($0.unicodeScalars.prefix(Self.maxNote))) })
    }

    public static let maxText = 4096
    /// A note is the model's own prose, kept whole up to this many characters.
    public static let maxNote = 32_768

    static func capped(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(maxText)))
    }

    /// A step of the terminal (Android's only kind).
    public var isTerminal: Bool { tool == nil || tool == TerminalTool.name }
}
