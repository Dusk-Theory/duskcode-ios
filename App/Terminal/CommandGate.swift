// The state the user sees around the model's commands: the chosen mode, a pause, the
// command marked for review. What happens to each command is DuskShell's CommandPolicy.
import DuskCore
import DuskShell
import Foundation
import Observation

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

// The global default is kept in the Keychain (`ProtectedPreferences`) where a shell command
// cannot change it; a chat's own mode is in its sealed policy and comes with each command
// (`Command.access`). Pending commands and results stay in memory.
@MainActor @Observable
final class CommandGate {
    @ObservationIgnored private let console: Console
    @ObservationIgnored private let preferences: ProtectedPreferences?

    private(set) var mode: CommandMode
    private(set) var pause: CommandPause?
    /// The model's command waits because its project uses a-Shell and a-Shell is not set
    /// up: the user sets it up, runs it once in the built-in shell, or stops (D20).
    private(set) var unavailable: Int64?
    /// Commands the user sent to the built-in shell once instead of a-Shell.
    @ObservationIgnored private var builtInOnce: Set<Int64> = []
    private var manual: Int64?
    @ObservationIgnored private var started: Int64?
    @ObservationIgnored private var submitted: Int64?
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var extended = false
    @ObservationIgnored private var lastOutcome: CommandOutcome?
    @ObservationIgnored private var checked: Int64?
    @ObservationIgnored private var repeats = 0

    /// `preferences` nil keeps the mode in memory only.
    init(console: Console, preferences: ProtectedPreferences? = nil) {
        self.console = console
        self.preferences = preferences
        mode = preferences?.string(.commandMode).flatMap(CommandMode.init(rawValue:)) ?? .ask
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
                                    last: result, repeats: repeats)
    }

    /// Choose the default mode. Anything but `.ask` waits until no turn runs.
    func choose(_ s: Snapshot, _ choice: CommandMode) {
        if choice != .ask, s.generating != nil || s.command != nil { return }
        // A failed write only means the next launch starts in ask.
        try? preferences?.set(choice.id, for: .commandMode)
        mode = choice
    }

    func revoke() {
        pause = nil
        mode = .ask
        // Should the item stay, overwrite it, so the next launch cannot bring the mode back.
        do {
            try preferences?.set(nil, for: .commandMode)
        } catch {
            try? preferences?.set(CommandMode.ask.id, for: .commandMode)
        }
    }

    /// Run the waiting command once in the built-in shell.
    func runBuiltInOnce(_ command: Command) {
        guard unavailable == command.id, !console.busy else { return }
        unavailable = nil
        builtInOnce.insert(command.id)
        started = command.id
        start(command)
    }

    /// Look again after the user came back from setting up a-Shell. True when the command
    /// may go on.
    func retryShell() -> Bool {
        guard unavailable != nil, ShellRouter.aShellReady() else { return false }
        unavailable = nil
        return true
    }

    /// Run the model's command in its shell, or hold it on the D20 question when that shell
    /// is a-Shell and a-Shell is not set up. False when held.
    @discardableResult
    func start(_ command: Command) -> Bool {
        let once = builtInOnce.contains(command.id)
        guard !command.unattended else { return false }
        if command.termux, !once, !ShellRouter.aShellReady() {
            unavailable = command.id
            return false
        }
        console.run(command.text, termux: command.termux && !once, seconds: command.timeout, request: command)
        return true
    }

    /// What the model reads for a refused command.
    static let refusal = "Refused by Duskcode: the command names the app's own data (Library/ or dusk.db). "
        + "Work inside the project folder."

    /// What the model reads for a native tool call the user declined.
    static let declined = "The user declined this tool call. Do not repeat it; ask the user or take another way."

    func stop() {
        pause = nil
        unavailable = nil
        stopping = true
        console.cancelTool()
    }

    func requireReview(_ command: Command?) {
        manual = command?.id
    }

    /// The user must act on this command: approve it, or approve sending its output. A
    /// native tool call waits for the user when `ToolGate` asks in the chat's mode.
    func needsApproval(_ command: Command) -> Bool {
        // Nobody is there to approve: `update` refuses it instead.
        if command.unattended { return false }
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
        if console.runningTool { return console.waitingOutside }
        return pause != nil || unavailable == command.id || needsApproval(command)
    }

    /// Look at the state and act: start the pending command, or return its result when it
    /// may be sent without asking. Called by `ChatViewModel` whenever the state changes and
    /// again when the console becomes idle, so it must be safe to call repeatedly.
    func update(_ s: Snapshot) -> ToolResult? {
        if s.generating == nil {
            stopping = false
            extended = false
            started = nil
            lastOutcome = nil
            checked = nil
            repeats = 0
            pause = nil
            unavailable = nil
            builtInOnce = []
        }
        guard let command = s.command else { return nil }
        if stopping || submitted == command.id { return nil }
        // An unattended turn (D23): the engine never shows one of its calls that would
        // wait, so this only backs it up. Nothing runs, a-Shell included, in any mode.
        if command.unattended {
            submitted = command.id
            return ToolResult(id: command.id, output: ToolGate.unattendedRefusal)
        }
        // A native tool call is never a shell command: the engine runs it (`allowed`).
        guard command.isTerminal else { return nil }
        // Whatever the mode: a command that names the app's own data never runs.
        if AccessPolicy.touchesAppData(command.text) {
            submitted = command.id
            return ToolResult(id: command.id, output: Self.refusal)
        }
        let policy = policy(command)
        let project = s.project(for: s.generating)
        let server = command.server == s.settings.endpoint || s.settings.profiles.contains { $0.endpoint == command.server }
        let matchesTurn = s.remote && s.settings.terminalTool && s.generating != nil && server
            && command.termux == (project?.termux ?? s.settings.termux) && command.root == (project?.path ?? "")
        switch policy.admit(CommandFacts(markedForReview: manual == command.id, matchesTurn: matchesTurn)) {
        case .allow: break
        case .ask: return nil
        case .review:
            requireReview(command)
            return nil
        }
        checkpoint(command, steps: s.settings.steps)
        if pause != nil || unavailable == command.id { return nil }
        if started != command.id {
            if console.busy { return nil }
            if start(command) { started = command.id }
            return nil
        }
        guard let result = console.reviewed.flatMap({ $0.id == command.id ? $0.execution : nil }) else {
            if !console.busy { requireReview(command) }
            return nil
        }
        guard policy.share() == .allow else { return nil }
        submitted = command.id
        return ToolResult(id: command.id, output: result.toolOutput)
    }
}
