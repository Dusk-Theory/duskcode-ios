// The built-in shell after a command could not be stopped. Every command is a thread of the
// app, and a thread cannot be killed: a command that ignores Stop, or that keeps a pipe of
// the shell open, may go on changing the process (working directory, environment, files)
// under every later command. Once that happens the shell runs nothing more until the app
// restarts (`IOSSystemShell.run`), and the user is told: the refusal is the command's output
// (red in the terminal) and the chat column shows a notice (`CrashWatch`, `IncidentBanner`).
import DuskCore
import DuskShell
import Foundation

final class ShellTaint: @unchecked Sendable {
    /// What could not be stopped.
    enum Cause: Sendable, Equatable {
        /// A Python command still ran 3 s after the interrupt (python3_ios.c abandons it), and
        /// its thread had not ended either when the line's grace was over.
        case pythonAbandoned
        /// The command's output pipes stayed open after Stop: something in the process still
        /// holds them (a descriptor it copied, a thread that kept running).
        case outputAbandoned
        /// A command's thread still had not returned 5 s after Stop (`ShellRun`): it ignores
        /// the kill, and the shell's queue waits behind it.
        case commandAbandoned
    }

    /// The app's shell: a taint goes to the log and raises the chat notice. Tests give their
    /// shell an instance of their own, so that a test's stuck command stops no other test.
    static let shared = ShellTaint { cause in
        AppLog.log(.fault, .shell, "a command could not be stopped (\(cause)); commands are refused until restart")
        Task { @MainActor in CrashWatch.shared.shellStopped() }
    }

    private let lock = NSLock()
    private var _cause: Cause?
    private let onTaint: @Sendable (Cause) -> Void

    /// `onTaint` runs once, on the first `taint(_:)`, on the caller's thread.
    init(onTaint: @escaping @Sendable (Cause) -> Void = { _ in }) {
        self.onTaint = onTaint
    }

    /// The refusal as a command's output: a red line in the terminal, plain text for the model.
    static var refusal: String { TerminalText.alert(uiString("shell_tainted", table: .terminal)) }
    /// The marker after the output of a run whose pipes were abandoned.
    static var outputAbandoned: String { TerminalText.alert(uiString("output_abandoned", table: .terminal)) }

    /// Why the shell refuses commands; nil while it runs them. Never cleared: only a new
    /// process is free of what the stuck command may still do.
    var cause: Cause? { lock.withLock { _cause } }

    /// Refuse every later command. The first cause is kept.
    func taint(_ cause: Cause) {
        let first = lock.withLock {
            guard _cause == nil else { return false }
            _cause = cause
            return true
        }
        if first { onTaint(cause) }
    }
}
