// The state the user sees around the model's commands: the chosen mode, a pause, the
// command marked for review. What happens to each command is DuskShell's CommandPolicy.
import DuskCore
import DuskShell
import Foundation
import Observation
import os

extension CommandMode {
    /// What `ProtectedPreferences` stores.
    var id: String { rawValue }
    /// String key of the title.
    var title: String {
        switch self {
        case .ask: "ask"
        case .run: "auto_run"
        case .bypass: "bypass"
        }
    }
    /// String key of the one-line explanation.
    var hint: String {
        switch self {
        case .ask: "ask_hint"
        case .run: "run_hint"
        case .bypass: "bypass_hint"
        }
    }
}

extension CommandPause {
    /// Key of the explanation, a plural string of the terminal table.
    var key: String {
        switch self {
        case .checkpoint: "checkpoint"
        case .repeatPause: "repeat_pause"
        }
    }
}

/// The default mode as the gate holds it, for the engine, which reads it off the main actor
/// (`ToolServices.app`).
enum DefaultAccess {
    private static let held = OSAllocatedUnfairLock(initialState: CommandMode.ask)

    static func hold(_ mode: CommandMode) { held.withLock { $0 = mode } }

    /// The stricter of the gate's mode and the stored one (missing or unknown is `.ask`):
    /// a write that failed, or an item changed behind the gate's back, never widens what
    /// the engine lets run.
    static func current(stored: String?) -> String {
        let stored = stored.flatMap(CommandMode.init(rawValue:)) ?? .ask
        return CommandMode.stricter(held.withLock { $0 }, stored).rawValue
    }
}

// The global default is kept in the Keychain (`ProtectedPreferences`) where a shell command
// cannot change it; a chat's own mode is in its sealed policy and comes with each command
// (`Command.access`). Pending commands and results stay in memory.
@MainActor @Observable
final class CommandGate {
    @ObservationIgnored private let console: Console
    @ObservationIgnored private let preferences: ProtectedPreferences?

    private(set) var mode: CommandMode {
        didSet { DefaultAccess.hold(mode) }
    }
    /// The last choice could not be stored: the mode stayed as it was (or became Manual
    /// approve), and the settings say so.
    private(set) var saveFailed = false
    private(set) var pause: CommandPause?
    private var manual: Int64?
    private var approved: Command?
    private var undelivered: ToolResult?
    private var withheld: Int64?
    @ObservationIgnored private var started: Int64?
    private var submitted: Int64?
    private var stopping = false
    @ObservationIgnored private var extended = false
    @ObservationIgnored private var lastOutcome: CommandOutcome?
    @ObservationIgnored private var checked: Int64?
    @ObservationIgnored private var repeats = 0

    /// `preferences` nil keeps the mode in memory only.
    init(console: Console, preferences: ProtectedPreferences? = nil) {
        self.console = console
        self.preferences = preferences
        mode = preferences?.string(.commandMode).flatMap(CommandMode.init(rawValue:)) ?? .ask
        DefaultAccess.hold(mode)
    }

    /// Continue after a pause. Views call `ChatViewModel.resume(_:)`, which also lets the
    /// gate look at the command again.
    func resume(_ command: Command) {
        guard command.id == checked else { return }
        if pause == .checkpoint { extended = true }
        repeats = 0
        pause = nil
    }

    /// The mode in force in the chat `s` shows: its own, else the default.
    func mode(for s: Snapshot) -> CommandMode {
        AccessPolicy.mode(global: mode, chat: s.policy.access)
    }

    /// The rules for a command: its chat's mode as read just before it was shown.
    private func policy(_ command: Command) -> CommandPolicy {
        CommandPolicy(mode: AccessPolicy.mode(global: mode, chat: command.access))
    }

    private func checkpoint(_ command: Command, steps: Int) {
        guard checked != command.id else { return }
        checked = command.id
        let result = console.reviewed.flatMap { $0.id == started ? $0.execution : nil }
            .map { CommandOutcome(command: $0.command, code: $0.report.code, output: $0.output) }
        if let result {
            repeats = CommandPolicy.repeats(after: lastOutcome, result, count: repeats)
            lastOutcome = result
        }
        pause = CommandPolicy.pause(step: command.step, stepLimit: steps, extended: extended, text: command.text,
                                    last: result, repeats: repeats, mode: AccessPolicy.mode(global: mode, chat: command.access),
                                    unattended: command.unattended)
    }

    /// Choose the default mode. Anything but `.ask` waits until no turn runs.
    func choose(_ s: Snapshot, _ choice: CommandMode) {
        if choice != .ask, s.generating != nil || s.command != nil { return }
        do {
            try preferences?.set(choice.id, for: .commandMode)
            saveFailed = false
            mode = choice
        } catch {
            // Not stored: a wider mode is not taken, a narrower one applies until the app quits.
            saveFailed = true
            mode = CommandMode.stricter(mode, choice)
        }
    }

    func revoke() {
        pause = nil
        mode = .ask
        // Should the item stay, overwrite it, so the next launch cannot bring the mode back.
        do {
            try preferences?.set(nil, for: .commandMode)
            saveFailed = false
        } catch {
            do {
                try preferences?.set(CommandMode.ask.id, for: .commandMode)
                saveFailed = false
            } catch {
                saveFailed = true
            }
        }
    }

    /// A tap authorizes one pending command and its output. `update` still checks the
    /// turn and the protected paths before starting the shell.
    func approve(_ command: Command, in s: Snapshot) {
        guard s.generating != nil, s.command == command, command.isTerminal, needsApproval(command),
              !console.busy, submitted != command.id, result(for: command) == nil, pause == nil else { return }
        approved = command
        manual = nil
    }

    /// What the model reads for a refused command.
    static let refusal = "Refused by Duskcode: the command names the app's own data (its Library folder or "
        + "dusk.db), which a command could corrupt while the app runs. Work in the workspace."

    /// What the model reads for a command that names an `.ssh` folder outside Full access.
    static let sshRefusal = "Refused by Duskcode: the command names .ssh, whose config, keys and known_hosts "
        + "decide which hosts ssh trusts. Only Full access reaches it; ask the user to switch this chat to Full "
        + "access or to change it at the terminal."

    /// What the model reads for a native tool call the user declined.
    static let declined = "The user declined this tool call. Do not repeat it; ask the user or take another way."

    func stop() {
        pause = nil
        approved = nil
        stopping = true
        console.cancelTool()
    }

    /// Retry the exact failed reply. It may be a refusal without a shell execution.
    func submissionFailed(_ result: ToolResult) {
        guard submitted == result.id else { return }
        approved = nil
        undelivered = result
        manual = result.id
    }

    func result(for command: Command) -> ToolResult? {
        if let undelivered, undelivered.id == command.id { return undelivered }
        guard withheld != command.id else { return nil }
        guard let (id, execution) = console.reviewed, id == command.id else { return nil }
        return ToolResult(id: id, output: execution.output, report: execution.report)
    }

    /// The user must act on this command: approve it, or approve sending its output. A
    /// native tool call waits for the user when `ToolGate` asks in the chat's mode.
    func needsApproval(_ command: Command) -> Bool {
        // Nobody is there to approve: `update` refuses it instead.
        if command.unattended || stopping || approved == command { return false }
        if (submitted == command.id || withheld == command.id) && manual != command.id { return false }
        guard command.isTerminal else { return toolDecision(command) == .ask }
        return policy(command).needsApproval(markedForReview: manual == command.id, hasResult: console.reviewed?.id == command.id)
    }

    /// `ToolGate`'s decision for a native call in its chat's mode; an unknown class asks.
    private func toolDecision(_ command: Command) -> ToolDecision {
        ToolGate.decide(command.accessClass ?? .write, mode: AccessPolicy.mode(global: mode, chat: command.access).rawValue,
                        unattended: command.unattended)
    }

    /// The pending native tool call when the chat's mode lets it run without asking; it is
    /// handed out once (`ChatViewModel` then sends `.approveTool`).
    func allowed(_ s: Snapshot) -> Command? {
        guard let command = s.command, !command.isTerminal, s.generating != nil, !stopping, submitted != command.id,
              toolDecision(command) == .allow else { return nil }
        submitted = command.id
        return command
    }

    /// The turn stands still until the user does something.
    func waiting(_ command: Command?) -> Bool {
        guard let command else { return false }
        guard command.isTerminal else { return needsApproval(command) }
        if console.runningTool { return false }
        return pause != nil || needsApproval(command)
    }

    /// Look at the state and act: start the pending command, or return its result when it
    /// may be sent without asking. Called by `ChatViewModel` whenever the state changes and
    /// again when the console becomes idle, so it must be safe to call repeatedly.
    func update(_ s: Snapshot) -> ToolResult? {
        if s.generating == nil {
            stopping = false
            extended = false
            started = nil
            approved = nil
            undelivered = nil
            withheld = nil
            manual = nil
            lastOutcome = nil
            checked = nil
            repeats = 0
            pause = nil
            return nil
        }
        guard let command = s.command else { return nil }
        if stopping || submitted == command.id { return nil }
        let policy = policy(command)
        // An unattended turn (D23): outside Full access the engine never shows one of its
        // calls that would wait, so this only backs it up. In Full access its commands run
        // as in any turn, but nothing may wait for a user who is not there.
        if command.unattended, policy.mode != .bypass {
            submitted = command.id
            return ToolResult(id: command.id, output: ToolGate.unattendedRefusal)
        }
        // A native tool call is never a shell command: the engine runs it (`allowed`).
        guard command.isTerminal else { return nil }
        // Whatever the mode: a command that names the app's own data never runs; one that
        // names `.ssh` runs only in Full access.
        // `~` and $HOME are the shell's HOME, the app container; the folder is in the workspace.
        let workspace = IOSSystemShell.workspace.path(percentEncoded: false)
        let pwd = command.root.hasPrefix("/") ? command.root : workspace + "/" + command.root
        if AccessPolicy.touchesAppData(command.text, home: NSHomeDirectory(), pwd: pwd) {
            submitted = command.id
            return ToolResult(id: command.id, output: Self.refusal)
        }
        if policy.mode != .bypass, AccessPolicy.touchesSSH(command.text) {
            submitted = command.id
            return ToolResult(id: command.id, output: Self.sshRefusal)
        }
        let consent = approved == command
        let server = command.server == s.settings.endpoint || s.settings.profiles.contains { $0.endpoint == command.server }
        let matchesTurn = s.remote && s.settings.terminalTool && server && command.root == s.generating.flatMap(s.root(for:))
        // Losing access after launch cannot undo the command. Keep the turn waiting for
        // the shell and withhold this result even if access returns before it finishes.
        if started == command.id && !matchesTurn { withheld = command.id }
        if withheld == command.id {
            guard !console.runningTool else { return nil }
            submitted = command.id
            let status = console.reviewed?.id == command.id ? "finished" : "was interrupted"
            return ToolResult(id: command.id, output: "The command \(status). Duskcode withheld its output because access changed.")
        }
        let facts = CommandFacts(markedForReview: manual == command.id, matchesTurn: matchesTurn)
        switch policy.admit(facts, approved: consent) {
        case .allow:
            if !consent { checkpoint(command, steps: s.settings.steps) }
        case .ask where matchesTurn && !command.unattended: return nil
        case .ask, .review:
            // A stale request must never run in a different folder or receive its output.
            submitted = command.id
            return ToolResult(id: command.id, output: "Refused by Duskcode: the command no longer matches the running turn.")
        }
        if pause != nil { return nil }
        if started != command.id {
            if console.busy { return nil }
            started = command.id
            console.run(command.text, seconds: command.timeout, request: command)
            return nil
        }
        guard let result = result(for: command) else {
            if !console.busy {
                started = nil
                approved = nil
                manual = command.id
            }
            return nil
        }
        guard policy.share(approved: consent) == .allow else { return nil }
        submitted = command.id
        return result
    }
}
