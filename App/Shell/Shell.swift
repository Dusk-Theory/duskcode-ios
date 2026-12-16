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
    /// Who waits for the command: a question of ssh (a password) is shown to the user only
    /// for `.user` and `.agent`. By default nobody is there, and nothing asks.
    var requester: ShellRequester = .unattended
}

/// Who started a command, so who can answer it (`SSHPromptBroker`).
enum ShellRequester: Sendable, Equatable {
    /// The user: a typed line, a code block, the file check.
    case user
    /// The model, in turn `turn` (the user message it answers) that the user watches.
    case agent(turn: Int64)
    /// Nobody watches (a schedule, a shortcut, a test): never ask.
    case unattended

    var isAgent: Bool {
        if case .agent = self { true } else { false }
    }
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
}

extension Shell {
    func interrupt() {}
    func resize(columns: Int, rows: Int) {}
    var pagerActive: Bool { false }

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
