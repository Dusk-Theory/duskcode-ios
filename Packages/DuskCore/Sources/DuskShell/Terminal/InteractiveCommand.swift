// Whether a command line starts a full-screen program. Only a line typed at the terminal
// prompt gets a screen and a keyboard; the agent's commands and code blocks run with stdin
// and the tty at /dev/null, where vim, less or top would wait until the time limit. Those
// runs are refused at once with the non-interactive form that works instead. Everything
// else runs: ssh without a remote command, sftp or an interpreter read their end of input
// from /dev/null and end by themselves.
import Foundation

public enum InteractiveCommand {
    /// The first full-screen program of a line.
    public struct Refusal: Sendable, Equatable {
        /// The program's name as written, without its folder.
        public let program: String
    }

    /// Programs that draw the screen and wait for keys.
    static let fullScreen: Set<String> = [
        "vim", "vi", "nano", "less", "more", "man", "top", "telnet", "mosh",
    ]

    /// The first full-screen program of `line`, if any: lists and pipelines split, variable
    /// assignments before the name skipped.
    public static func program(_ line: String) -> String? {
        refusal(line)?.program
    }

    /// The first full-screen program of `line`, if any.
    public static func refusal(_ line: String) -> Refusal? {
        for words in commands(line) {
            guard let name = words.first.map({ ($0 as NSString).lastPathComponent }) else { continue }
            if fullScreen.contains(name) { return Refusal(program: name) }
        }
        return nil
    }

    /// Words of each simple command.
    private static func commands(_ line: String) -> [[String]] {
        ShellScript.steps(line).flatMap { step in
            pipeline(step.text).map { segment in
                let words = ShellScript.words(segment, home: "~", pwd: ".", status: 0)
                return Array(words.map(\.text).drop { $0.contains("=") && !$0.hasPrefix("=") && !$0.contains("/") })
            }
        }
    }

    /// Split at unquoted single `|`.
    private static func pipeline(_ text: String) -> [String] {
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        var quote: Unicode.Scalar?
        var escaped = false
        for scalar in text.unicodeScalars {
            if escaped {
                escaped = false
            } else if scalar == "\\", quote != "'" {
                escaped = true
            } else if let open = quote {
                if scalar == open { quote = nil }
            } else if scalar == "'" || scalar == "\"" {
                quote = scalar
            } else if scalar == "|" {
                parts.append(String(current))
                current = String.UnicodeScalarView()
                continue
            }
            current.append(scalar)
        }
        parts.append(String(current))
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
