// Whether a command line needs a keyboard. Only a line typed at the terminal prompt gets one
// (the terminal feeds its stdin); the agent's commands and code blocks run with stdin
// /dev/null, so such a program would end at once or wait for nothing. Those runs are refused
// with the form that works instead.
import Foundation

public enum InteractiveCommand {
    /// Why a program needs a keyboard, which decides the form the refusal suggests.
    public enum Kind: Sendable, Equatable {
        /// A full-screen or line-editing program: vim, less, man, top.
        case screen
        /// ssh to a host without a remote command: a login shell.
        case remoteShell
        /// sftp without a batch file: its own prompt.
        case sftp
        /// An interpreter started without a script or code.
        case repl
    }

    /// The first program of a line that needs a keyboard.
    public struct Refusal: Sendable, Equatable {
        /// The program's name as written, without its folder.
        public let program: String
        public let kind: Kind
    }

    /// Programs that always wait for keyboard input.
    static let alwaysInteractive: Set<String> = [
        "vim", "vi", "nano", "ed", "less", "more", "man", "top", "telnet", "mosh",
    ]
    /// Interpreters that read from the keyboard when started without arguments.
    static let replWithoutArguments: Set<String> = [
        "python", "python3", "ipython", "lua", "luajit", "node", "jsc", "irb", "bc", "dc", "sqlite3", "lldb",
    ]

    /// The first program of `line` that needs a keyboard, if any: lists and pipelines split,
    /// variable assignments before the name skipped.
    public static func program(_ line: String) -> String? {
        refusal(line)?.program
    }

    /// The first program of `line` that needs a keyboard and why, if any. ssh with a remote
    /// command (or -N, -T, -W, -O), scp and `sftp -b` need none.
    public static func refusal(_ line: String) -> Refusal? {
        for words in commands(line) {
            guard let name = words.first.map({ ($0 as NSString).lastPathComponent }) else { continue }
            let arguments = Array(words.dropFirst())
            if alwaysInteractive.contains(name) { return Refusal(program: name, kind: .screen) }
            if replWithoutArguments.contains(name), arguments.isEmpty { return Refusal(program: name, kind: .repl) }
            if name == "ssh", SSHLine(arguments, takingValue: SSHLine.sshValued).opensShell {
                return Refusal(program: name, kind: .remoteShell)
            }
            if name == "sftp", !SSHLine(arguments, takingValue: SSHLine.sftpValued).has("b") {
                return Refusal(program: name, kind: .sftp)
            }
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

/// The arguments of an ssh or sftp line as OpenSSH's getopt reads them: flags may be grouped
/// (`-vT`), an option that takes a value takes the rest of its word or else the next word
/// (`-p22`, `-p 22`), `--` ends the options, and the first operand is the destination.
struct SSHLine {
    /// ssh's options that take a value (ssh(1)).
    static let sshValued = Set("BbcDEeFIiJLlmOoPpQRSWw")
    /// sftp's options that take a value (sftp(1)).
    static let sftpValued = Set("BbcDFiJloPRSsX")
    /// ssh options that need no remote command: no shell (-N), no terminal (-T: the session
    /// reads the empty stdin, as `ssh -T git@github.com` does), stdio forwarding (-W) and a
    /// control command to a master connection (-O).
    static let noShell = Set("NTWO")

    /// The option letters given, values left out.
    private(set) var flags: Set<Character> = []
    /// The words after the options: the destination, then the remote command.
    private(set) var operands: [String] = []

    init(_ arguments: [String], takingValue valued: Set<Character>) {
        var index = 0
        while index < arguments.count {
            let word = arguments[index]
            index += 1
            if word == "--" {
                operands = Array(arguments[index...])
                return
            }
            guard word.hasPrefix("-"), word.count > 1 else {
                operands = Array(arguments[(index - 1)...])
                return
            }
            let letters = Array(word.dropFirst())
            for (offset, letter) in letters.enumerated() {
                flags.insert(letter)
                guard valued.contains(letter) else { continue }
                // The rest of the word is the value; without a rest, the next word is.
                if offset == letters.count - 1 { index += 1 }
                break
            }
        }
    }

    func has(_ letter: Character) -> Bool { flags.contains(letter) }

    /// ssh would log in to a shell that waits for the keyboard: a destination, no remote
    /// command after it, and no option that runs without one.
    var opensShell: Bool {
        operands.count == 1 && flags.isDisjoint(with: Self.noShell)
    }
}
