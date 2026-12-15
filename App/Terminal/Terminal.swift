// The adapter every command goes through, manual or requested by the model.
import DuskCore
import Foundation

/// A command that could not start, with text for the user.
struct ShellFailure: LocalizedError, Sendable {
    var message: String
    var errorDescription: String? { message }
}

final class Terminal: Sendable {
    /// Local comparison of two inventories (`Engine.diff`).
    typealias Diff = @Sendable (_ before: [String: String], _ after: [String: String], _ partial: Bool) -> Changes

    let shells: [ShellEnvironment: any Shell]
    let diff: Diff

    init(shells: [any Shell] = [IOSSystemShell(), AShellShortcut()], diff: @escaping Diff) {
        self.shells = Dictionary(shells.map { ($0.environment, $0) }, uniquingKeysWith: { first, _ in first })
        self.diff = diff
    }

    /// Folder of project `root` (relative to the workspace) or the workspace itself.
    /// Both environments use it: a-Shell reaches it through its bookmark of the workspace.
    static func folder(_ root: String) -> URL {
        root.isEmpty ? IOSSystemShell.workspace
            : IOSSystemShell.workspace.appending(path: root, directoryHint: .isDirectory)
    }

    /// Create the project folder if needed and check that the shell can enter it.
    /// Throws with the text of `project_unavailable`.
    func prepare(root: String, termux: Bool) async throws {
        guard validPath(root) else { throw ShellFailure(message: uiString("project_unavailable", table: .diagnostics)) }
        let result = try await shell("pwd", termux: termux, timeout: 10, root: root, create: true)
        guard result.code == 0 else { throw ShellFailure(message: uiString("project_unavailable", table: .diagnostics)) }
    }

    /// Run one command in the project (`tracked`, so the report carries file changes).
    /// Never throws for a failing command: the failure is the `output`. Throws only
    /// `CancellationError`.
    func execute(_ command: String, termux: Bool, timeout: Int, root: String = "") async throws -> Execution {
        try await tracked(root: root, termux: termux) {
            let start = DispatchTime.now()
            let result: ShellResult
            do {
                guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, command.count <= 8192 else {
                    throw ShellFailure(message: uiString("command_size", table: .terminal))
                }
                result = try await self.shell(command, termux: termux, timeout: timeout, root: root)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                result = ShellResult(code: nil, text: uiString("execution_error", table: .terminal, error.localizedDescription))
            }
            let output = result.code.map { uiString("exit_output", table: .terminal, $0, result.text) } ?? result.text
            return Execution(command: command, output: output, termux: termux,
                             report: Report(elapsed: IOSSystemShell.milliseconds(since: start), code: result.code, changes: nil),
                             root: root)
        }
    }

    /// The raw call: merged output and exit code, capped at `limit` characters. The
    /// built-in shell starts in the project folder; a-Shell enters it with `enterProject`.
    func shell(_ command: String, termux: Bool, timeout: Int, limit: Int = 32768, root: String = "",
               create: Bool = false) async throws -> ShellResult {
        try Task.checkCancellation()
        let environment = ShellEnvironment(termux: termux)
        guard let shell = shells[environment] else {
            throw ShellFailure(message: uiString("execution_error", table: .terminal, environment.rawValue))
        }
        var request = ShellRequest(command: command, cwd: nil, timeout: timeout, outputLimit: limit)
        switch environment {
        case .ios:
            guard let folder = Self.enter(root, create: create) else { return ShellResult(code: 125, text: "") }
            request.cwd = folder
        case .aShell:
            if create { _ = Self.enter(root, create: true) }
            request.command = enterProject(root, create: create) + command
        }
        let output = try await shell.run(request)
        return ShellResult(code: output.code.map(Int.init), text: output.text)
    }

    /// Stop whatever runs in either environment.
    func cancel() async {
        for shell in shells.values { await shell.cancel() }
    }

    /// Walk into `root` one component at a time like `enterProject`: refuse symlinks,
    /// optionally create missing folders, never fall back to the workspace. nil when the
    /// project cannot be entered (the shell's exit code 125).
    static func enter(_ root: String, create: Bool = false) -> URL? {
        let manager = FileManager.default
        var folder = IOSSystemShell.workspace
        if !manager.fileExists(atPath: folder.path(percentEncoded: false)) {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        guard !root.isEmpty else { return folder }
        guard validPath(root) else { return nil }
        for component in root.split(separator: "/") {
            folder = folder.appending(path: String(component), directoryHint: .isDirectory)
            let path = folder.path(percentEncoded: false)
            var info = stat()
            if lstat(path, &info) != 0 {
                guard create, (try? manager.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else {
                    return nil
                }
                continue
            }
            guard (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
        }
        return folder
    }
}
