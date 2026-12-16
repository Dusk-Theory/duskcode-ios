// The decision what happens to each command the model asks for: run it, ask the user, or
// pause. Pure: the app gathers the facts and keeps the state the user sees (CommandGate).

/// What to do with a command now.
public enum CommandDecision: Sendable, Equatable {
    /// Go ahead without asking: run the command, or send its output to the model.
    case allow
    /// Leave it to the user, who approves by hand; nothing to do until they act.
    case ask
    /// The command does not belong to the running turn: mark it for review by hand, so
    /// it is never run automatically.
    case review
}

/// Facts about a pending command, gathered by the app.
public struct CommandFacts: Sendable, Equatable {
    /// The user, or a failure, marked this command for review by hand.
    let markedForReview: Bool
    /// The command belongs to the running turn: a remote provider with the terminal tool is
    /// connected, a turn is generating, and the command's server, environment and project
    /// are the turn's.
    let matchesTurn: Bool

    /// Facts as `markedForReview` and `matchesTurn` describe them.
    public init(markedForReview: Bool, matchesTurn: Bool) {
        self.markedForReview = markedForReview
        self.matchesTurn = matchesTurn
    }
}

/// What a finished command gave, as far as repeat detection needs it.
public struct CommandOutcome: Sendable, Equatable {
    /// The command line that ran.
    let command: String
    /// Exit code; nil when it timed out, hit the output limit or never started.
    let code: Int?
    /// What the user and the model read.
    let output: String

    /// An outcome as `command`, `code` and `output` describe it.
    public init(command: String, code: Int?, output: String) {
        self.command = command
        self.code = code
        self.output = output
    }
}

/// The permission rules for the model's commands in one mode. A stricter mode never
/// allows what a looser one does not: `ask` runs nothing by itself, `run` runs but asks
/// before sharing output, `bypass` also shares.
public struct CommandPolicy: Sendable, Equatable {
    /// The user's mode.
    public let mode: CommandMode

    /// The rules of `mode`.
    public init(mode: CommandMode) { self.mode = mode }

    /// Approval covers just this command and its result. It cannot change which turn a
    /// command belongs to. Automatic execution may still pause.
    public func admit(_ facts: CommandFacts, approved: Bool = false) -> CommandDecision {
        if !approved && (mode == .ask || facts.markedForReview) { return .ask }
        return facts.matchesTurn ? .allow : .review
    }

    /// Only Auto-run asks after running a command automatically.
    public func share(approved: Bool = false) -> CommandDecision {
        approved || mode == .bypass ? .allow : .ask
    }

    /// The user must act on the command: approve it, or approve sending its output.
    /// `hasResult` is true once the command finished and its output waits for review.
    public func needsApproval(markedForReview: Bool, hasResult: Bool) -> Bool {
        mode == .ask || markedForReview || (mode == .run && hasResult)
    }

    /// How many times in a row the same outcome came back, counting `current`: the same
    /// command with the same exit code, and for a success also the same output.
    public static func repeats(after previous: CommandOutcome?, _ current: CommandOutcome, count: Int) -> Int {
        let same = previous.map {
            $0.command == current.command && $0.code == current.code && (current.code != 0 || $0.output == current.output)
        } ?? false
        return same ? count + 1 : 1
    }

    /// Whether automatic execution pauses before command number `step` of the turn with
    /// text `text`. It pauses past `stepLimit` (0 is no limit) unless the user already
    /// continued past it (`extended`), and when the command repeats the last one (`last`)
    /// that came back the same `repeats` times: 6 times for a success, 3 for a failure.
    /// Full access (`mode` `.bypass`) has no repeat pause: the user chose not to be asked.
    /// An `unattended` run in Full access has no checkpoint either: nobody could continue it.
    public static func pause(step: Int64, stepLimit: Int, extended: Bool, text: String, last: CommandOutcome?,
                             repeats: Int, mode: CommandMode = .ask, unattended: Bool = false) -> CommandPause? {
        if unattended, mode == .bypass { return nil }
        if !extended, stepLimit > 0, step > Int64(stepLimit) { return .checkpoint }
        guard mode != .bypass else { return nil }
        if let last, text == last.command, repeats >= (last.code == 0 ? 6 : 3) { return .repeatPause }
        return nil
    }
}
