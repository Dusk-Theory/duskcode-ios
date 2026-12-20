import DuskCore
import Foundation

/// One command line, run in a fresh shell.
struct ShellRequest: Sendable, Equatable {
    /// The command line, run like `sh -c`.
    var command: String
    /// Working directory, an absolute URL; nil is the workspace root.
    var cwd: URL?
    /// Seconds before the command is killed.
    var timeout: Int
    /// Most characters of output in the result's text: longer output is shortened to its
    /// head and tail (`OutputWindow`). The command is never stopped for its output.
    var outputLimit: Int = 32768
    /// Ask programs for colour (`CLICOLOR`, `TERM`): only for the user's own runs, whose
    /// output the terminal draws. The model always gets plain text.
    var colors = false
    /// The terminal's keyboard, only for a line the user typed at the prompt; nil gives the
    /// command /dev/null as stdin and tty, so it can never wait for input.
    var input: ShellInput?
}

/// Something a running command reports before it ends.
enum ShellEvent: Sendable, Equatable {
    /// A chunk of output (stdout and stderr merged), raw bytes as the command wrote them.
    case output(Data)
}

/// Where a shell reports `ShellEvent`s; called on any thread.
typealias ShellEvents = @Sendable (ShellEvent) -> Void

struct ShellOutput: Sendable, Equatable {
    var stdout: String
    var stderr: String
    /// stdout and stderr in the order they arrived (what the user and the model read).
    var text: String
    /// Exit status; nil when the command timed out or never started.
    var code: Int32?
    /// Wall time in milliseconds.
    var elapsed: Int64
    /// Where the command line ended (after its `cd`s), relative to the workspace; nil when
    /// unknown or outside it.
    var folder: String?
}

/// A way to run one command and wait for it: `IOSSystemShell`, or a stand-in in tests.
protocol Shell: Sendable {
    var rawInput: Bool { get }
    var completions: Set<String> { get }
    /// Run and wait, reporting output to `events` as it arrives. Returns a result
    /// for every command that started, also on timeout (`code == nil`, `text` says why).
    /// Throws only when it cannot start or when the calling task is cancelled: cancellation
    /// must kill the command and throw `CancellationError`.
    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput
    /// Kill the running command from outside its task (the Stop button). No-op when idle.
    func cancel() async
    /// Ctrl-C at the terminal: SIGINT for the program running now, and no further commands
    /// of its line. No-op when idle.
    func interrupt()
    /// The terminal's size in cells changed.
    func resize(columns: Int, rows: Int)
    /// The running program reads the tty rather than stdin (`ShellInput.send(_:toTTY:)`).
    var pagerActive: Bool { get }
    /// Start `request` beside whatever runs and return at once: a background job. Nothing
    /// flows until the caller `adopt`s it. Throws when it cannot start.
    func background(_ request: ShellRequest) throws -> any BackgroundLine
    /// The model's command running now, sent to the background: its `run` call returns at
    /// once (`ShellDetached`) and the line goes on. nil when nothing can be sent.
    func detach() -> (any BackgroundLine)?
}

/// A line running in the background, owned by whoever adopted it.
protocol BackgroundLine: Sendable {
    /// From now on its output (what it printed so far first; `true` for stderr) and its end,
    /// once, go here.
    func adopt(output: @escaping @Sendable (Data, Bool) -> Void, done: @escaping @Sendable (JobEnd) -> Void)
    /// Stop it; it ends as cancelled.
    func cancel()
}

/// What `Shell.run` throws for a command sent to the background while it ran.
struct ShellDetached: Error {}

extension Shell {
    var rawInput: Bool { false }
    var completions: Set<String> { IOSSystemShell.commands }
    func interrupt() {}
    func resize(columns: Int, rows: Int) {}
    var pagerActive: Bool { false }
    func background(_ request: ShellRequest) throws -> any BackgroundLine {
        throw ShellFailure(message: "background jobs are not available in this shell")
    }
    func detach() -> (any BackgroundLine)? { nil }

    /// Run and wait without live events.
    func run(_ request: ShellRequest) async throws -> ShellOutput {
        try await run(request, events: { _ in })
    }
}

/// What the UI and the model see of a finished command.
/// `output` is "exit <code>\n<text>" (string `exit_output`) or an explanation.
struct Execution: Sendable, Equatable {
    var command: String
    var output: String
    var report: Report = Report()
    var root: String = ""
    /// The merged output without the exit-code line, as the terminal shows it.
    var text: String = ""
    /// Where the command line ended, relative to the workspace (see `ShellOutput.folder`).
    var folder: String?
}

/// Merged output and exit code of the low-level call.
struct ShellResult: Sendable, Equatable {
    var code: Int?
    var text: String
    var folder: String?
}
