// The permission mode and the decision what happens to each command the model asks for.
import DuskCore
import Foundation
import Observation

enum CommandMode: String, CaseIterable, Sendable {
    /// Confirm each command and review its output.
    case ask
    /// Run automatically, ask before sharing output.
    case run
    /// Run and share output without asking.
    case bypass

    var id: String { rawValue }
    /// String key of the title.
    var title: String {
        switch self {
        case .ask: "ask"
        case .run: "auto_run"
        case .bypass: "bypass"
        }
    }
}

/// Why automatic execution paused. The raw value is the key of the explanation, a plural
/// string of the terminal table.
enum CommandPause: String, Sendable {
    /// The turn reached `Settings.steps` commands.
    case checkpoint = "checkpoint"
    /// The same command keeps giving the same result.
    case repeatPause = "repeat_pause"
}

// Only the user's choice is global. Pending commands and results stay in memory.
@MainActor @Observable
final class CommandGate {
    private static let key = "command_mode"
    @ObservationIgnored private let console: Console
    @ObservationIgnored private let defaults: UserDefaults?

    private(set) var mode: CommandMode
    private(set) var pause: CommandPause?
    private var manual: Int64?
    @ObservationIgnored private var started: Int64?
    @ObservationIgnored private var submitted: Int64?
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var extended = false
    @ObservationIgnored private var lastExecution: Execution?
    @ObservationIgnored private var checked: Int64?
    @ObservationIgnored private var repeats = 0

    init(console: Console, defaults: UserDefaults? = nil) {
        self.console = console
        self.defaults = defaults
        mode = defaults?.string(forKey: Self.key).flatMap(CommandMode.init(rawValue:)) ?? .ask
    }

    /// Continue after a pause. Views call `ChatViewModel.resume(_:)`, which also lets the
    /// gate look at the command again.
    func resume(_ command: Command) {
        guard command.id == checked else { return }
        if pause == .checkpoint { extended = true }
        repeats = 0
        pause = nil
    }

    private func checkpoint(_ command: Command, steps: Int) {
        guard checked != command.id else { return }
        checked = command.id
        let result = console.reviewed.flatMap { $0.id == started ? $0.execution : nil }
        if let result {
            let same = lastExecution.map {
                $0.command == result.command && $0.report.code == result.report.code
                    && (result.report.code != 0 || $0.output == result.output)
            } ?? false
            repeats = same ? repeats + 1 : 1
            lastExecution = result
        }
        if !extended, steps > 0, command.step > Int64(steps) {
            pause = .checkpoint
        } else if let result, command.text == result.command, repeats >= (result.report.code == 0 ? 6 : 3) {
            pause = .repeatPause
        } else {
            pause = nil
        }
    }

    /// Choose a mode. Anything but `.ask` needs a connected provider with the terminal tool
    /// and no running turn.
    func choose(_ s: Snapshot, _ choice: CommandMode) {
        if choice != .ask, !s.remote || !s.settings.terminalTool || s.generating != nil || s.command != nil { return }
        defaults?.set(choice.id, forKey: Self.key)
        mode = choice
    }

    func revoke() {
        pause = nil
        defaults?.removeObject(forKey: Self.key)
        mode = .ask
    }

    func stop() {
        pause = nil
        stopping = true
        console.cancelTool()
    }

    func requireReview(_ command: Command?) {
        manual = command?.id
    }

    /// The user must act on this command: approve it, or approve sending its output.
    func needsApproval(_ command: Command) -> Bool {
        mode == .ask || manual == command.id || (mode == .run && console.reviewed?.id == command.id)
    }

    /// The turn stands still until the user does something.
    func waiting(_ command: Command?) -> Bool {
        guard let command else { return false }
        return !console.runningTool && (pause != nil || needsApproval(command))
    }

    /// Look at the state and act: start the pending command, or return its result when it
    /// may be sent without asking. Called by `ChatViewModel` whenever the state changes and
    /// again when the console becomes idle, so it must be safe to call repeatedly.
    func update(_ s: Snapshot) -> ToolResult? {
        if s.generating == nil {
            stopping = false
            extended = false
            started = nil
            lastExecution = nil
            checked = nil
            repeats = 0
            pause = nil
        }
        guard let command = s.command else { return nil }
        if stopping || mode == .ask || submitted == command.id || manual == command.id { return nil }
        let project = s.project(for: s.generating)
        if !s.remote || !s.settings.terminalTool || s.generating == nil || command.server != s.settings.endpoint
            || command.termux != (project?.termux ?? s.settings.termux) || command.root != (project?.path ?? "") {
            requireReview(command)
            return nil
        }
        checkpoint(command, steps: s.settings.steps)
        if pause != nil { return nil }
        if started != command.id {
            if console.busy { return nil }
            started = command.id
            console.run(command.text, termux: command.termux, seconds: command.timeout, request: command)
            return nil
        }
        guard let result = console.reviewed.flatMap({ $0.id == command.id ? $0.execution : nil }) else {
            if !console.busy { requireReview(command) }
            return nil
        }
        if mode != .bypass { return nil }
        submitted = command.id
        return ToolResult(id: command.id, output: result.output)
    }
}
