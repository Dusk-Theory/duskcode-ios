// "Check files and output": the commands that prove the shell can create, edit, rename
// and delete files in the workspace and report stdout, stderr and the exit code, and what
// each one must print. The app runs them through the same adapter as any command.
import Foundation

/// Four commands that create, edit, rename and delete a file in a fresh folder, then check
/// stdout, stderr and exit code 7. The built-in shell has no `printf` redirection to stderr,
/// so it writes with `echo` and gets its stderr line from `ls` of a missing name.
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

    /// The check with folder `.dusk-check-<id>`.
    public init(id: UUID = UUID()) {
        let id = id.uuidString.lowercased()
        let dir = ".dusk-check-\(id)"
        self.id = id
        steps = [
            Step(stage: .create, command: "umask 077 && mkdir \(dir) && cd \(dir) && echo -n \(id) > first && cat first",
                 expectation: .exactly(id)),
            Step(stage: .edit, command: "cd \(dir) && echo -n -ok >> first && mv first second && cat second",
                 expectation: .exactly("\(id)-ok")),
            Step(stage: .clean,
                 command: "cd \(dir) && test -f second && rm second && cd .. && rmdir \(dir) && test ! -e \(dir) && printf 'clean'",
                 expectation: .exactly("clean")),
            Step(stage: .streams, command: "echo stdout-test; ls stderr-test; exit 7", expectation: .streams),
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
