// Whether a native tool call runs at once or waits for the user, by its access class and
// the chat's access mode. Deny by default: a mode this does not know asks.

public enum ToolDecision: Sendable, Equatable {
    /// Run without asking.
    case allow
    /// Wait until the user allows or declines.
    case ask
    /// Answer with a refusal at once: nobody is there to ask (an unattended turn).
    case refuse
}

/// The gate in front of the native tools. The terminal is not decided here: each command
/// goes through `CommandPolicy` in the app, as it always has.
public enum ToolGate {
    /// The engine runs the call itself without showing it: reads of the chat's own folders
    /// and its task board. Everything else waits as the turn's `Command` for the app.
    public static func runsUnasked(_ access: ToolAccess) -> Bool {
        access == .read
    }

    /// The decision for a call shown to the app. `mode` is the access mode in force for the
    /// chat (a `CommandMode` raw value: "ask" is Manual approve, "run" Auto-run, "bypass"
    /// Full access). Manual approve asks for write, network and shell; the looser modes
    /// let them run; an unknown mode asks.
    ///
    /// An `unattended` turn (a schedule's or a shortcut's run, D23) has nobody to ask: in
    /// Full access it runs what the chat would run, since the user chose not to be asked;
    /// in any other mode whatever would have asked in Manual approve is refused. The
    /// terminal counts as `.shell` here.
    public static func decide(_ access: ToolAccess, mode: String, unattended: Bool = false) -> ToolDecision {
        if runsUnasked(access) { return .allow }
        if unattended { return mode == fullAccess ? .allow : .refuse }
        return ["run", fullAccess].contains(mode) ? .allow : .ask
    }

    /// The raw value of Full access (`CommandMode.bypass`).
    public static let fullAccess = "bypass"

    /// The mode in force for a chat: its own choice when it made a valid one, else the
    /// default (`AccessPolicy.mode` in the app).
    public static func mode(default global: String, chat: String?) -> String {
        if let chat, ["ask", "run", fullAccess].contains(chat) { return chat }
        return global
    }

    /// Whether the chat's own call to `tool` may go on in `mode`: only a tool the mode
    /// keeps. Checked for every call, not only left out of the tools offered, so a model
    /// that names a hidden tool is refused. An agent's calls are checked against its brief
    /// instead (`AgentBrief`).
    public static func permits(_ tool: String, in mode: ChatMode) -> Bool {
        mode.allows(tool)
    }

    /// What the model reads for a call outside the chat's mode.
    public static func modeRefusal(_ tool: String, mode: ChatMode) -> String {
        "Refused by Duskcode: \(tool.prefix(64)) is not available in \(mode.rawValue) mode. "
            + (mode == .plan ? "Plan mode only reads; the user switches the mode to have the plan carried out."
                : "Hand the work to an agent with ask_agent.")
    }

    /// What the model reads for a call to a tool the turn does not offer (switched off, or
    /// not one of the app's).
    public static func notOffered(_ tool: String) -> String {
        "Refused by Duskcode: \(tool.prefix(64)) is not one of the tools of this chat. Use only the tools you were given."
    }

    /// What the model reads for a call refused in an unattended turn.
    public static let unattendedRefusal = "Refused by Duskcode: this run was started by a schedule or a shortcut "
        + "and nobody can approve it outside Full access. Only reading tools work here; leave changes and commands "
        + "to the user."
}
