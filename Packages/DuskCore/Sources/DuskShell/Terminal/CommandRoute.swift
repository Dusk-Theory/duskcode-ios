// Facts about a command line that decide where it can run: which programs it calls, whether
// the built-in shell has them all, and whether one needs a keyboard (no shell here has a
// terminal for input, so those belong in a-Shell's own window).
import Foundation

public enum CommandRoute {
    /// Programs that always wait for keyboard input.
    static let alwaysInteractive: Set<String> = [
        "vim", "vi", "nano", "ed", "less", "more", "man", "top", "ssh", "sftp", "telnet", "mosh",
    ]
    /// Interpreters that read from the keyboard when started without arguments.
    static let replWithoutArguments: Set<String> = [
        "python", "python3", "ipython", "lua", "luajit", "node", "jsc", "irb", "bc", "dc", "sqlite3", "lldb",
    ]

    /// The program of every simple command of `line`: lists and pipelines split, variable
    /// assignments before the name skipped.
    public static func programs(_ line: String) -> [String] {
        commands(line).compactMap(\.first)
    }

    /// Every program of `line` is one of `available` (the built-in shell's commands and
    /// builtins). False for an empty line.
    public static func builtInOnly(_ line: String, available: Set<String>) -> Bool {
        let names = programs(line)
        return !names.isEmpty && names.allSatisfy(available.contains)
    }

    /// The first program of `line` that needs a keyboard, if any.
    public static func interactive(_ line: String) -> String? {
        for words in commands(line) {
            guard let name = words.first.map({ ($0 as NSString).lastPathComponent }) else { continue }
            if alwaysInteractive.contains(name) { return name }
            if replWithoutArguments.contains(name), words.count == 1 { return name }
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
