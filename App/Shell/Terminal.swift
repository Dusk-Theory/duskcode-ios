// The adapter every command goes through, manual or requested by the model.
import DuskCore
import DuskShell
import Foundation

/// A command that could not start, with text for the user.
struct ShellFailure: LocalizedError, Sendable {
    var message: String
    var errorDescription: String? { message }
}

final class Terminal: Sendable {
    /// Local comparison of two inventories (`Engine.diff`).
    typealias Diff = @Sendable (_ before: [String: String], _ after: [String: String], _ partial: Bool) -> Changes

    let shell: any Shell
    let diff: Diff

    init(shell: any Shell = IOSSystemShell(), diff: @escaping Diff) {
        self.shell = shell
        self.diff = diff
    }

    /// Folder of project `root` (relative to the workspace) or the workspace itself.
    static func folder(_ root: String) -> URL {
        root.isEmpty ? IOSSystemShell.workspace
            : IOSSystemShell.workspace.appending(path: root, directoryHint: .isDirectory)
    }

    /// Create the project folder if needed and check that the shell can enter it.
    /// Throws with the text of `project_unavailable`.
    func prepare(root: String) async throws {
        guard validPath(root) else { throw ShellFailure(message: uiString("project_unavailable", table: .diagnostics)) }
        let result = try await shell("pwd", timeout: 10, root: root, create: true)
        guard result.code == 0 else { throw ShellFailure(message: uiString("project_unavailable", table: .diagnostics)) }
    }

    /// Run one command in the project (`tracked`, so the report carries file changes).
    /// `colors` asks programs for ANSI colour (the user's runs); `events` gets output as it
    /// streams; `input` is the terminal's keyboard for a line the user typed. `output` is
    /// plain text whatever the command printed. `requester` decides whether ssh may ask the
    /// user for a password. Never throws for a failing command: the failure is the `output`.
    /// Throws only `CancellationError`.
    func execute(_ command: String, timeout: Int, root: String = "", colors: Bool = false, input: ShellInput? = nil,
                 requester: ShellRequester = .unattended,
                 events: @escaping ShellEvents = { _ in }) async throws -> Execution {
        try await tracked(root: root) {
            let start = DispatchTime.now()
            let result: ShellResult
            do {
                guard !command.isBlank, command.count <= Limits.command else {
                    throw ShellFailure(message: uiString("command_size", table: .terminal, uiNumber(Limits.command)))
                }
                result = try await self.shell(command, timeout: timeout, root: root, colors: colors, input: input,
                                              requester: requester, events: events)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                result = ShellResult(code: nil, text: uiString("execution_error", table: .terminal, error.localizedDescription))
            }
            let plain = AnsiParser.plain(result.text)
            let output = result.code.map { uiString("exit_output", table: .terminal, $0, plain) } ?? plain
            return Execution(command: command, output: output,
                             report: Report(elapsed: IOSSystemShell.milliseconds(since: start), code: result.code, changes: nil),
                             root: root, text: result.text, folder: result.folder)
        }
    }

    /// The raw call: merged output and exit code, capped at `limit` characters, started in
    /// the project folder.
    func shell(_ command: String, timeout: Int, limit: Int = 32768, root: String = "",
               create: Bool = false, colors: Bool = false, input: ShellInput? = nil,
               requester: ShellRequester = .unattended,
               events: @escaping ShellEvents = { _ in }) async throws -> ShellResult {
        try Task.checkCancellation()
        guard let folder = Self.enter(root, create: create) else { return ShellResult(code: 125, text: "") }
        let request = ShellRequest(command: command, cwd: folder, timeout: timeout, outputLimit: limit, colors: colors,
                                   input: input, requester: requester)
        let output = try await shell.run(request, events: events)
        return ShellResult(code: output.code.map(Int.init), text: output.text, folder: output.folder)
    }

    /// Stop whatever runs.
    func cancel() async {
        await shell.cancel()
    }

    /// Ctrl-C for the running command (`Shell.interrupt`).
    func interrupt() {
        shell.interrupt()
    }

    func resize(columns: Int, rows: Int) {
        shell.resize(columns: columns, rows: rows)
    }

    var pagerActive: Bool { shell.pagerActive }

    /// Folder of project `root` in the workspace (`projectFolder(_:in:create:)`). nil when
    /// the project cannot be entered (the shell's exit code 125).
    static func enter(_ root: String, create: Bool = false) -> URL? {
        projectFolder(root, in: IOSSystemShell.workspace, create: create)
    }
}
