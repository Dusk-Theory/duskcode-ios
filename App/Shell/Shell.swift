import DuskCore
import Foundation

/// Where a command runs. The core's `termux` flag (Project, Command, Settings) selects it:
/// false is the built-in shell, true the external one.
enum ShellEnvironment: String, Sendable, CaseIterable {
    /// ios_system inside the app process; HOME and projects under Documents/workspace.
    case ios
    /// a-Shell, driven through a user-installed Shortcut (the Termux analogue).
    case aShell

    init(termux: Bool) { self = termux ? .aShell : .ios }
    var termux: Bool { self == .aShell }
}

/// One non-interactive command line, run in a fresh shell.
struct ShellRequest: Sendable, Equatable {
    /// The command line, run like `sh -c`.
    var command: String
    /// Working directory: an absolute URL for `.ios`; ignored by `.aShell`, where the
    /// command itself enters the project (`enterProject`). nil is the workspace root.
    var cwd: URL?
    /// Seconds before the command is killed.
    var timeout: Int
    /// Most UTF-8 bytes of output kept; beyond it the command is stopped.
    var outputLimit: Int = 32768
    /// Ask programs for colour (`CLICOLOR`, `TERM`): only for the user's own runs, whose
    /// output the terminal draws. The model always gets plain text.
    var colors = false
}

/// Something a running command reports before it ends.
enum ShellEvent: Sendable, Equatable {
    /// A chunk of output (stdout and stderr merged), raw bytes as the command wrote them.
    case output(Data)
    /// The command waits outside this app.
    case waiting(ShellWait)
}

enum ShellWait: Sendable, Equatable {
    /// Shortcuts is opening a-Shell.
    case shortcut
    /// a-Shell runs the command; the app waits for its status file.
    case aShell
}

/// Where a shell reports `ShellEvent`s; called on any thread.
typealias ShellEvents = @Sendable (ShellEvent) -> Void

struct ShellOutput: Sendable, Equatable {
    var stdout: String
    var stderr: String
    /// stdout and stderr in the order they arrived (what the user and the model read).
    var text: String
    /// Exit status; nil when the command timed out, hit the output limit or never started.
    var code: Int32?
    /// Wall time in milliseconds.
    var elapsed: Int64
    /// Where the command line ended (after its `cd`s), relative to the workspace; nil when
    /// unknown or outside it.
    var folder: String?
}

/// A way to run one command and wait for it. Implementations: `IOSSystemShell`,
/// `AShellShortcut`.
protocol Shell: Sendable {
    var environment: ShellEnvironment { get }
    /// Whether the environment can run commands now (a-Shell installed and set up).
    func available() async -> Bool
    /// Run and wait, reporting output and waits to `events` as they happen. Returns a result
    /// for every command that started, also on timeout (`code == nil`, `text` says why).
    /// Throws only when it cannot start or when the calling task is cancelled: cancellation
    /// must kill the command and throw `CancellationError`.
    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput
    /// Kill the running command from outside its task (the Stop button). No-op when idle.
    func cancel() async
}

extension Shell {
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
    var termux: Bool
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
