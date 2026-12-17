// How a request of the built-in shell ends when it does not end well: refused by a tainted
// shell, abandoned with a command that cannot be stopped, or without its output drained.
import DuskCore
import DuskShell
import Foundation

extension IOSSystemShell {
    /// A stopped command kept its thread (`ShellRun`'s watchdog): it may never return, and
    /// the queue would wait behind it for good. The shell is tainted, the request is answered
    /// with what it printed so far, and so is every request of the same shell waiting for
    /// the queue. Whatever the queue does once the command returns, if ever, reaches no one.
    static func abandon(_ run: ShellRun, _ reply: ShellReply, _ taint: ShellTaint) {
        run.note(ShellTaint.refusal)
        taint.taint(.commandAbandoned)
        reply.resume(run.reason == .cancelled ? .failure(CancellationError()) : .success(run.output(status: 0, elapsed: 0)))
        for queued in waiting.removeAll(sharing: taint) {
            queued.resume(.success(refused(queued.events)))
        }
    }

    /// A command can stop the process' state from being restored (`ShellTaint`): nothing
    /// runs, and the output says why.
    static func refused(_ events: ShellEvents) -> ShellOutput {
        let notice = ShellTaint.refusal
        events(.output(Data(notice.utf8)))
        return ShellOutput(stdout: "", stderr: notice, text: notice, code: nil, elapsed: 0)
    }

    /// `dash ARG…` as ios_system reads it: each argument between record separators (0x1E),
    /// which ios_system passes on as written (no quote removal, no `$`, `~` or glob
    /// expansion), and with one in the line it reads no redirection or pipe either: dash
    /// alone parses the line. nil when an argument holds a separator or a NUL.
    static func dashCommand(_ arguments: [String]) -> String? {
        let separator = "\u{1E}"
        guard !arguments.contains(where: { $0.contains(separator) || $0.contains("\0") }) else { return nil }
        return (["dash"] + arguments.map { separator + $0 + separator }).joined(separator: " ")
    }

    /// Waits for the output, and taints the shell when part of the line could not be stopped.
    /// Something in the process may still hold a write end; the time limit stays armed
    /// meanwhile, so the wait ends at most `drainGrace` after a stop (or after the commands,
    /// if they ended later). Python's counts are the process', so a Python command left running
    /// is only told apart while no other line runs (`onLine`: this one runs on a thread of its
    /// own and counts itself).
    func finish(_ run: ShellRun, _ readers: OutputDrain, pythonAbandoned: Int, onLine: Bool) {
        let ended = DispatchTime.now()
        let drained = readers.wait {
            run.stoppedAt.map { max($0, ended) + Self.drainGrace }
        }
        let alone = ShellLine.running == (onLine ? 1 : 0)
        let cause: ShellTaint.Cause? = !drained ? .outputAbandoned
            : alone && PythonCommands.leftRunning(since: pythonAbandoned, stopped: max(run.stoppedAt ?? ended, ended),
                                                  grace: Self.drainGrace) ? .pythonAbandoned : nil
        guard let cause else { return }
        if cause == .outputAbandoned { run.note(ShellTaint.outputAbandoned) }
        run.note(ShellTaint.refusal)
        taint.taint(cause)
    }

    /// How long the output may stay open after a stop.
    static let drainGrace = DispatchTimeInterval.seconds(2)

    func failure(_ message: String, _ start: DispatchTime) -> ShellOutput {
        ShellOutput(stdout: "", stderr: message, text: uiString("execution_error", table: .terminal, message), code: nil,
                    elapsed: Self.milliseconds(since: start))
    }
}
