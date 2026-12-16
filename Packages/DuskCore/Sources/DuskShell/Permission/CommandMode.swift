// The user's permission mode for the model's commands and why automatic execution stops.

/// How much the user lets the model's commands run without asking. `allCases` goes from
/// the strictest mode to the loosest; the raw value is what the app stores.
public enum CommandMode: String, CaseIterable, Sendable {
    /// Confirm each command and the automatic return of its output in one step.
    case ask
    /// Run automatically, ask before sharing output.
    case run
    /// Run and share output without asking.
    case bypass

    /// The one of `a` and `b` that asks more: when two sources of the mode disagree, the
    /// narrower one decides.
    public static func stricter(_ a: CommandMode, _ b: CommandMode) -> CommandMode {
        allCases.firstIndex(of: a)! <= allCases.firstIndex(of: b)! ? a : b
    }
}

/// Why automatic execution paused until the user resumes.
public enum CommandPause: Sendable, Equatable {
    /// The turn reached the step limit (`Settings.steps`).
    case checkpoint
    /// The same command keeps giving the same result.
    case repeatPause
}
