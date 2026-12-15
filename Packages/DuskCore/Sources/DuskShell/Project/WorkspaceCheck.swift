// "Check files and output": the commands that prove an environment can create, edit, rename
// and delete files in the workspace and report stdout, stderr and the exit code, and what
// each one must print. The app runs them through the same adapter as any command.
import Foundation

/// Four commands that create, edit, rename and delete a file in a fresh folder, then check
/// stdout, stderr and exit code 7. a-Shell runs the Android commands as they are (dash); the
/// built-in shell has no `printf` redirection to stderr, so it writes with `echo` and gets
/// its stderr line from `ls` of a missing name.
public struct WorkspaceCheck: Sendable, Equatable {
    /// What a step proves, in the order the steps run.
    public enum Stage: Sendable, Equatable, CaseIterable {
        case create, edit, clean, streams
    }

    /// One command of the check and what its output must show.
    public struct Step: Sendable, Equatable {
        /// What the step proves; the app names a failed step by it.
        public let stage: Stage
        /// The command line, run in the project like any command.
        public let command: String
        let expectation: Expectation

        /// Whether `output` passes the step. `output` is what the user sees of the finished
        /// command, the exit line written by `format(code, text)` (the app's `exit_output`).
        public func passes(_ output: String, format: (Int, String) -> String) -> Bool {
            switch expectation {
            case let .exactly(text):
                return output.trimmingTrailingWhitespace() == format(0, text)
            case .streams:
                return output.hasPrefix(format(7, "")) && output.contains("stdout-test") && output.contains("stderr-test")
            }
        }
    }

    enum Expectation: Sendable, Equatable {
        /// Exit code 0 and exactly this text, trailing whitespace aside.
        case exactly(String)
        /// Exit code 7 with the stdout and the stderr line.
        case streams
    }

    /// Names the folder and is the content of the file: a lowercase UUID.
    public let id: String
    /// The commands in the order they run; the check stops at the first that fails.
    public let steps: [Step]

    /// The check for the built-in shell (`termux` false) or a-Shell, with folder
    /// `.dusk-check-<id>`.
    public init(termux: Bool, id: UUID = UUID()) {
        let id = id.uuidString.lowercased()
        let dir = ".dusk-check-\(id)"
        let commands: (create: String, edit: String, clean: String, streams: String)
        if termux {
            commands = ("umask 077 && mkdir \(dir) && cd \(dir) && printf '%s' \(id) > first && cat first",
                        "cd \(dir) && printf '%s' '-ok' >> first && mv first second && cat second",
                        "cd \(dir) && test -f second && rm second && cd .. && rmdir \(dir) && test ! -e \(dir) && printf 'clean'",
                        "printf 'stdout-test\\n'; printf 'stderr-test\\n' >&2; exit 7")
        } else {
            commands = ("umask 077 && mkdir \(dir) && cd \(dir) && echo -n \(id) > first && cat first",
                        "cd \(dir) && echo -n -ok >> first && mv first second && cat second",
                        "cd \(dir) && test -f second && rm second && cd .. && rmdir \(dir) && test ! -e \(dir) && printf 'clean'",
                        "echo stdout-test; ls stderr-test; exit 7")
        }
        self.id = id
        steps = [
            Step(stage: .create, command: commands.create, expectation: .exactly(id)),
            Step(stage: .edit, command: commands.edit, expectation: .exactly("\(id)-ok")),
            Step(stage: .clean, command: commands.clean, expectation: .exactly("clean")),
            Step(stage: .streams, command: commands.streams, expectation: .streams),
        ]
    }

    /// The folder the check creates and removes, relative to the project.
    public var directory: String { ".dusk-check-\(id)" }
}

extension String {
    /// The text without trailing whitespace and newlines.
    func trimmingTrailingWhitespace() -> String {
        var text = self
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return text
    }
}
