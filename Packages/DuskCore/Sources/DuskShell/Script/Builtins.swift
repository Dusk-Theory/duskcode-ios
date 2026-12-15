// The builtins that only a shell can have (`cd`, `exit`, `test`, `printf`, …), run by
// IOSSystemShell in place of ios_system for one simple command of a ShellScript list.
import Foundation

/// Where a builtin writes and what it returns.
public struct BuiltinResult: Equatable, Sendable {
    /// Exit status, 0...255.
    public internal(set) var status: Int32
    /// Text for standard output.
    public internal(set) var stdout = ""
    /// Text for standard error.
    public internal(set) var stderr = ""
    /// The builtin was `exit`: stop the list with `status`.
    public internal(set) var exit = false
    /// The new working directory after `cd`.
    public internal(set) var cwd: URL?
}

/// Where the output of a builtin goes, parsed from its redirections.
public struct BuiltinRedirect: Equatable, Sendable {
    /// A stream, or a file path as written (relative to the working directory) that is
    /// truncated or appended to.
    public enum Target: Equatable, Sendable { case stdout, stderr, file(String, append: Bool) }
    /// Where standard output goes.
    public internal(set) var out = Target.stdout
    /// Where standard error goes.
    public internal(set) var err = Target.stderr
}

/// The shell builtins the built-in environment runs itself.
public enum Builtins {
    /// Command names run here instead of by ios_system, when the step has no pipe.
    public static let names: Set<String> = ["cd", "exit", "true", "false", ":", "test", "[", "printf", "umask"]

    /// Separate redirections (`>f`, `> f`, `>>f`, `2>f`, `2>&1`, `>&2`, `1>&2`, `&>f`)
    /// from the arguments.
    public static func redirections(_ words: [ScriptWord]) -> (args: [String], redirect: BuiltinRedirect)? {
        var args: [String] = []
        var redirect = BuiltinRedirect()
        var i = 0
        let operators = ["&>>", "&>", "2>>", "2>&1", "2>", "1>&2", ">&2", "1>>", "1>", ">>", ">"]
        while i < words.count {
            let word = words[i]
            guard word.bare, let op = operators.first(where: { word.text.hasPrefix($0) }) else {
                args.append(word.text)
                i += 1
                continue
            }
            if op == "2>&1" { redirect.err = redirect.out; i += 1; continue }
            if op == "1>&2" || op == ">&2" { redirect.out = redirect.err; i += 1; continue }
            var target = String(word.text.dropFirst(op.count))
            if target.isEmpty {
                guard i + 1 < words.count else { return nil }
                i += 1
                target = words[i].text
            }
            let append = op.hasSuffix(">>")
            let file = BuiltinRedirect.Target.file(target, append: append)
            switch op {
            case "2>", "2>>": redirect.err = file
            case "&>", "&>>": redirect.out = file; redirect.err = file
            default: redirect.out = file
            }
            i += 1
        }
        return (args, redirect)
    }

    /// Run builtin `args[0]` in `cwd`. `last` is the status of the previous step.
    public static func run(_ args: [String], cwd: URL, home: URL, last: Int32) -> BuiltinResult {
        let name = args[0]
        let rest = Array(args.dropFirst())
        switch name {
        case "true", ":": return BuiltinResult(status: 0)
        case "false": return BuiltinResult(status: 1)
        case "exit":
            guard let first = rest.first else { return BuiltinResult(status: last, exit: true) }
            guard let code = Int32(first) else {
                return BuiltinResult(status: 2, stderr: "exit: \(first): numeric argument required\n", exit: true)
            }
            return BuiltinResult(status: code & 0xff, exit: true)
        case "cd":
            return cd(rest, cwd: cwd, home: home)
        case "umask":
            if let mask = rest.first {
                guard let value = mode_t(mask, radix: 8) else {
                    return BuiltinResult(status: 1, stderr: "umask: \(mask): invalid mask\n")
                }
                _ = umask(value)
                return BuiltinResult(status: 0)
            }
            let current = umask(0o022)
            _ = umask(current)
            return BuiltinResult(status: 0, stdout: String(format: "%04o\n", current))
        case "test", "[":
            var operands = rest
            if name == "[" {
                guard operands.last == "]" else { return BuiltinResult(status: 2, stderr: "[: missing ]\n") }
                operands.removeLast()
            }
            switch test(operands, cwd: cwd) {
            case let .some(value): return BuiltinResult(status: value ? 0 : 1)
            case .none: return BuiltinResult(status: 2, stderr: "\(name): unsupported expression\n")
            }
        case "printf":
            guard let format = rest.first else { return BuiltinResult(status: 2, stderr: "usage: printf format [arguments]\n") }
            guard let output = printf(format, Array(rest.dropFirst())) else {
                return BuiltinResult(status: 1, stderr: "printf: field width or precision over \(fieldLimit)\n")
            }
            return BuiltinResult(status: 0, stdout: output)
        default:
            return BuiltinResult(status: 127, stderr: "\(name): command not found\n")
        }
    }

    private static func cd(_ args: [String], cwd: URL, home: URL) -> BuiltinResult {
        let path = args.first(where: { $0 != "-P" && $0 != "-L" }) ?? home.path
        let target = path.hasPrefix("/") ? URL(filePath: path, directoryHint: .isDirectory)
            : cwd.appending(path: path, directoryHint: .isDirectory)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &directory), directory.boolValue else {
            return BuiltinResult(status: 1, stderr: "cd: \(path): No such file or directory\n")
        }
        return BuiltinResult(status: 0, cwd: target.standardizedFileURL)
    }

    /// POSIX `test` for the forms scripts use: one operand, `!`, unary file and string
    /// tests, string and integer comparison, and `-a`/`-o` between them.
    static func test(_ args: [String], cwd: URL) -> Bool? {
        if let index = args.firstIndex(of: "-o"), index > 0 {
            guard let left = test(Array(args[..<index]), cwd: cwd),
                  let right = test(Array(args[(index + 1)...]), cwd: cwd) else { return nil }
            return left || right
        }
        if let index = args.firstIndex(of: "-a"), index > 0 {
            guard let left = test(Array(args[..<index]), cwd: cwd),
                  let right = test(Array(args[(index + 1)...]), cwd: cwd) else { return nil }
            return left && right
        }
        switch args.count {
        case 0: return false
        case 1: return !args[0].isEmpty
        case 2:
            if args[0] == "!" { return test([args[1]], cwd: cwd).map { !$0 } }
            return unary(args[0], args[1], cwd: cwd)
        case 3:
            if args[0] == "!" { return test(Array(args.dropFirst()), cwd: cwd).map { !$0 } }
            return binary(args[0], args[1], args[2])
        default:
            if args[0] == "!" { return test(Array(args.dropFirst()), cwd: cwd).map { !$0 } }
            return nil
        }
    }

    private static func unary(_ op: String, _ operand: String, cwd: URL) -> Bool? {
        let path = operand.hasPrefix("/") ? operand : cwd.appending(path: operand).path
        var info = stat()
        let exists = stat(path, &info) == 0
        let type = info.st_mode & S_IFMT
        switch op {
        case "-n": return !operand.isEmpty
        case "-z": return operand.isEmpty
        case "-e": return exists
        case "-f": return exists && type == S_IFREG
        case "-d": return exists && type == S_IFDIR
        case "-s": return exists && info.st_size > 0
        case "-L", "-h":
            var link = stat()
            return lstat(path, &link) == 0 && (link.st_mode & S_IFMT) == S_IFLNK
        case "-r": return access(path, R_OK) == 0
        case "-w": return access(path, W_OK) == 0
        case "-x": return access(path, X_OK) == 0
        default: return nil
        }
    }

    private static func binary(_ left: String, _ op: String, _ right: String) -> Bool? {
        switch op {
        case "=", "==": return left == right
        case "!=": return left != right
        default: break
        }
        guard let a = Int(left.trimmingCharacters(in: .whitespaces)),
              let b = Int(right.trimmingCharacters(in: .whitespaces)) else { return nil }
        switch op {
        case "-eq": return a == b
        case "-ne": return a != b
        case "-lt": return a < b
        case "-le": return a <= b
        case "-gt": return a > b
        case "-ge": return a >= b
        default: return nil
        }
    }

    /// The largest field width or precision `printf` accepts. Its output is built in memory,
    /// and the model chooses the format: `%999999999999s` would exhaust it.
    static let fieldLimit = 65536

    /// `printf` with backslash escapes and `%s %b %c %d %i %u %o %x %X %%`, flags and width.
    /// The format is reused while arguments remain, as in POSIX. nil when a width or
    /// precision is over `fieldLimit`.
    static func printf(_ format: String, _ arguments: [String]) -> String? {
        var output = ""
        var remaining = arguments[...]
        let chars = Array(format)
        repeat {
            let consumedBefore = remaining.count
            var i = 0
            while i < chars.count {
                let c = chars[i]
                if c == "\\" {
                    let (text, length) = escape(chars, at: i)
                    output += text
                    i += length
                    continue
                }
                guard c == "%", i + 1 < chars.count else { output.append(c); i += 1; continue }
                var spec = "%"
                var j = i + 1
                while j < chars.count, "-+ #0123456789.".contains(chars[j]) {
                    spec.append(chars[j])
                    j += 1
                }
                guard j < chars.count else { output += String(chars[i...]); break }
                let conversion = chars[j]
                i = j + 1
                if conversion == "%" { output.append("%"); continue }
                guard fieldsFit(spec) else { return nil }
                let argument = remaining.popFirst() ?? ""
                switch conversion {
                case "s": output += pad(argument, spec)
                case "b": output += pad(unescape(argument), spec)
                case "c": output += pad(argument.first.map(String.init) ?? "", spec)
                case "d", "i", "u", "o", "x", "X":
                    let value = Int64(argument.trimmingCharacters(in: .whitespaces))
                        ?? argument.first.flatMap { ($0 == "'" || $0 == "\"") ? argument.dropFirst().unicodeScalars.first.map { Int64($0.value) } : nil }
                        ?? 0
                    let letter = conversion == "i" ? "d" : String(conversion)
                    output += String(format: spec + "ll" + letter, value)
                default:
                    output += spec + String(conversion)
                }
            }
            if remaining.isEmpty || remaining.count == consumedBefore { break }
        } while true
        return output
    }

    /// Every number in `spec` (width, precision) is at most `fieldLimit`.
    private static func fieldsFit(_ spec: String) -> Bool {
        spec.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).allSatisfy { Int($0).map { $0 <= fieldLimit } ?? false }
    }

    private static func pad(_ text: String, _ spec: String) -> String {
        let flags = spec.dropFirst()
        let left = flags.contains("-")
        let parts = flags.drop(while: { "-+ #0".contains($0) }).split(separator: ".", omittingEmptySubsequences: false)
        var value = text
        if parts.count > 1, let precision = Int(parts[1]) { value = String(value.prefix(precision)) }
        guard let first = parts.first, let width = Int(first), width > value.count else { return value }
        let padding = String(repeating: " ", count: width - value.count)
        return left ? value + padding : padding + value
    }

    private static func unescape(_ text: String) -> String {
        let chars = Array(text)
        var output = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                let (piece, length) = escape(chars, at: i)
                output += piece
                i += length
            } else {
                output.append(chars[i])
                i += 1
            }
        }
        return output
    }

    /// The text of the escape starting at `chars[index]` (a backslash) and its length.
    private static func escape(_ chars: [Character], at index: Int) -> (String, Int) {
        guard index + 1 < chars.count else { return ("\\", 1) }
        switch chars[index + 1] {
        case "n": return ("\n", 2)
        case "t": return ("\t", 2)
        case "r": return ("\r", 2)
        case "a": return ("\u{07}", 2)
        case "b": return ("\u{08}", 2)
        case "f": return ("\u{0C}", 2)
        case "v": return ("\u{0B}", 2)
        case "\\": return ("\\", 2)
        case "0"..."7":
            var digits = ""
            var j = index + 1
            if chars[j] == "0" { j += 1 }
            while j < chars.count, digits.count < 3, ("0"..."7").contains(chars[j]) {
                digits.append(chars[j])
                j += 1
            }
            let scalar = UInt32(digits, radix: 8).flatMap(Unicode.Scalar.init) ?? "\0"
            return (String(Character(scalar)), j - index)
        default: return ("\\" + String(chars[index + 1]), 2)
        }
    }
}
