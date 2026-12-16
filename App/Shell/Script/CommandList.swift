// The lists of the built-in shell: `a; b && c || d`, the builtins of `ShellScript`, and
// `sh FILE` / `sh -c TEXT`, which ios_system cannot run (its `sh` looks for `dash` for a
// file, which the app does not have). Every other command goes to ios_system
// (`IOSSystemShell.runCommand`).
import DuskShell
import Foundation

extension IOSSystemShell {
    /// The streams every command of a line shares.
    struct LineStreams {
        let stdin: UnsafeMutablePointer<FILE>
        let stdout: UnsafeMutablePointer<FILE>
        let stderr: UnsafeMutablePointer<FILE>
    }

    /// How deep `sh` may run scripts from scripts: a script that runs itself stops there.
    private static let maxScriptDepth = 8
    /// The largest script `sh FILE` reads.
    private static let maxScriptBytes = 1 << 20

    /// Runs the list `text` as sh would and returns its last status. `typed` is a line the
    /// user typed at the terminal; the model's lines are not.
    func runList(_ text: String, cwd: inout URL, depth: Int, _ run: ShellRun, _ streams: LineStreams,
                 typed: Bool) -> Int32 {
        let home = Self.workspace
        var status: Int32 = 0
        for step in ShellScript.steps(text) {
            if run.reason != nil || run.interrupted { break }
            if step.join == .and && status != 0 { continue }
            if step.join == .or && status == 0 { continue }
            let words = ShellScript.words(step.text, home: home.path(percentEncoded: false),
                                          pwd: cwd.path(percentEncoded: false), status: status)
            let piped = ShellScript.hasPipe(step.text)
            if let name = words.first?.text, words.first?.bare == true, Builtins.names.contains(name),
               !piped, let parsed = Builtins.redirections(words) {
                let result = Builtins.run(parsed.args, cwd: cwd, home: home, last: status)
                write(result.stdout, to: parsed.redirect.out, cwd: cwd, streams)
                write(result.stderr, to: parsed.redirect.err, cwd: cwd, streams)
                status = result.status
                if let next = result.cwd { cwd = next }
                if result.exit { break }
            } else if !piped, let subshell = ShellScript.subshell(words) {
                status = runSubshell(subshell, cwd: cwd, depth: depth, run, streams, typed: typed)
            } else {
                status = runCommand(step.text, cwd: cwd, streams)
            }
        }
        return status
    }

    /// `sh FILE` or `sh -c TEXT` as a list of its own, with a working directory of its own.
    /// The model's commands are checked for the app's data and `.ssh` by their text
    /// (`AccessPolicy`); a script it runs is checked the same way, so the guard sees what
    /// the script will run.
    private func runSubshell(_ subshell: Subshell, cwd: URL, depth: Int, _ run: ShellRun, _ streams: LineStreams,
                             typed: Bool) -> Int32 {
        guard depth < Self.maxScriptDepth else {
            fputs("sh: scripts nested too deep\n", streams.stderr)
            return 2
        }
        let text: String
        switch subshell {
        case let .text(command):
            text = command
        case let .file(path):
            guard let script = Self.script(at: Self.resolve(path, in: cwd)) else {
                fputs("sh: \(path): cannot open\n", streams.stderr)
                return 127
            }
            text = script
        }
        if !typed, AccessPolicy.touchesAppData(text) || AccessPolicy.touchesSSH(text) {
            fputs("sh: the script names the app's data or an .ssh folder; run it at the terminal\n", streams.stderr)
            return 126
        }
        var scriptCwd = cwd
        return runList(text, cwd: &scriptCwd, depth: depth + 1, run, streams, typed: typed)
    }

    /// The text of a regular file of at most `maxScriptBytes`, else nil.
    private static func script(at url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: maxScriptBytes + 1), data.count <= maxScriptBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func resolve(_ path: String, in cwd: URL) -> URL {
        path.hasPrefix("/") ? URL(filePath: path) : cwd.appending(path: path)
    }

    /// A builtin's output, to the line's streams or a redirection's file.
    private func write(_ text: String, to target: BuiltinRedirect.Target, cwd: URL, _ streams: LineStreams) {
        guard !text.isEmpty else { return }
        switch target {
        case .stdout: fputs(text, streams.stdout)
        case .stderr: fputs(text, streams.stderr)
        case let .file(path, append):
            guard let file = fopen(Self.resolve(path, in: cwd).path(percentEncoded: false), append ? "a" : "w") else {
                fputs("\(path): \(String(cString: strerror(errno)))\n", streams.stderr)
                return
            }
            fputs(text, file)
            fclose(file)
        }
    }
}
