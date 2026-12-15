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
}

struct ShellOutput: Sendable, Equatable {
    var stdout: String
    var stderr: String
    /// stdout and stderr in the order they arrived (what the user and the model read).
    var text: String
    /// Exit status; nil when the command timed out, hit the output limit or never started.
    var code: Int32?
    /// Wall time in milliseconds.
    var elapsed: Int64
}

/// A way to run one command and wait for it. Implementations: `IOSSystemShell`,
/// `AShellShortcut`.
protocol Shell: Sendable {
    var environment: ShellEnvironment { get }
    /// Whether the environment can run commands now (a-Shell installed and set up).
    func available() async -> Bool
    /// Run and wait. Returns a result for every command that started, also on timeout
    /// (`code == nil`, `text` says why). Throws only when it cannot start or when the
    /// calling task is cancelled: cancellation must kill the command and throw
    /// `CancellationError`.
    func run(_ request: ShellRequest) async throws -> ShellOutput
    /// Kill the running command from outside its task (the Stop button). No-op when idle.
    func cancel() async
}

/// What the UI and the model see of a finished command.
/// `output` is "exit <code>\n<text>" (string `exit_output`) or an explanation.
struct Execution: Sendable, Equatable {
    var command: String
    var output: String
    var termux: Bool
    var report: Report = Report()
    var root: String = ""
}

/// Merged output and exit code of the low-level call.
struct ShellResult: Sendable, Equatable {
    var code: Int?
    var text: String
}
