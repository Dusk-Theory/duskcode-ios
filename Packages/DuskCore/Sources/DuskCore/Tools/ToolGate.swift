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
    /// An `unattended` turn (a schedule's or a shortcut's run, D23) is refused whatever
    /// would have asked in Manual approve, whatever the chat's mode: Full access does not
    /// reach a run nobody watches. The terminal counts as `.shell` here.
    public static func decide(_ access: ToolAccess, mode: String, unattended: Bool = false) -> ToolDecision {
        if runsUnasked(access) { return .allow }
        if unattended { return .refuse }
        return ["run", "bypass"].contains(mode) ? .allow : .ask
    }

    /// What the model reads for a call refused in an unattended turn.
    public static let unattendedRefusal = "Refused by Duskcode: this run was started by a schedule or a shortcut "
        + "and nobody can approve it. Only reading tools work here; leave changes and commands to the user."
}
