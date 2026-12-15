// The command line of the built-in environment. ios_system runs one simple command at a
// time (with pipes and redirections) but has no shell: no lists, `exit`, `test` or
// `printf`. This file splits a command line into the list sh would run (`;`, newlines,
// `&&`, `||`) and into words; Builtins.swift provides the few builtins that only a shell
// can have. Everything else goes to ios_system unchanged.
import Foundation

/// One simple command of a list and the operator that joins it to the previous one.
public struct ScriptStep: Equatable, Sendable {
    public enum Join: Equatable, Sendable { case always, and, or }
    public internal(set) var join: Join
    public internal(set) var text: String
}

/// A word after quote removal. `bare` is false when any part of it was quoted, so `'>'`
/// stays an argument while `>` is a redirection.
public struct ScriptWord: Equatable, Sendable {
    public internal(set) var text: String
    public internal(set) var bare: Bool
}

public enum ShellScript {
    /// Split at unquoted `;`, newlines, `&&` and `||`. Comments (`#` at the start of a
    /// word) are dropped. Empty steps are skipped.
    public static func steps(_ line: String) -> [ScriptStep] {
        var steps: [ScriptStep] = []
        var current = ""
        var join = ScriptStep.Join.always
        var quote: Character?
        var escaped = false
        var comment = false
        let chars = Array(line)
        var i = 0

        func flush(_ next: ScriptStep.Join) {
            let text = current.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { steps.append(ScriptStep(join: join, text: text)) }
            current = ""
            join = next
        }

        while i < chars.count {
            let c = chars[i]
            if comment {
                if c == "\n" { comment = false; flush(.always) }
                i += 1
                continue
            }
            if escaped {
                current.append(c)
                escaped = false
            } else if let q = quote {
                current.append(c)
                if c == q { quote = nil } else if c == "\\" && q == "\"" { escaped = true }
            } else if c == "\\" {
                current.append(c)
                escaped = true
            } else if c == "'" || c == "\"" {
                quote = c
                current.append(c)
            } else if c == "#" && (current.isEmpty || current.last?.isWhitespace == true) {
                comment = true
            } else if c == ";" || c == "\n" {
                flush(.always)
            } else if c == "&", i + 1 < chars.count, chars[i + 1] == "&" {
                flush(.and)
                i += 1
            } else if c == "|", i + 1 < chars.count, chars[i + 1] == "|" {
                flush(.or)
                i += 1
            } else {
                current.append(c)
            }
            i += 1
        }
        flush(.always)
        return steps
    }

    /// Words of one simple command with quotes removed; `$HOME`, `$PWD`, `$?` and a
    /// leading `~` expanded outside single quotes.
    public static func words(_ text: String, home: String, pwd: String, status: Int32) -> [ScriptWord] {
        var words: [ScriptWord] = []
        var word = ""
        var bare = true
        var started = false
        var quote: Character?
        let chars = Array(text)
        var i = 0

        func variable(at index: Int) -> (value: String, length: Int)? {
            guard index + 1 < chars.count else { return nil }
            if chars[index + 1] == "?" { return (String(status), 2) }
            var name = ""
            var j = index + 1
            let braced = chars[j] == "{"
            if braced { j += 1 }
            while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" {
                name.append(chars[j])
                j += 1
            }
            if braced {
                guard j < chars.count, chars[j] == "}" else { return nil }
                j += 1
            }
            guard !name.isEmpty else { return nil }
            let value: String
            switch name {
            case "HOME": value = home
            case "PWD": value = pwd
            default: value = ProcessInfo.processInfo.environment[name] ?? ""
            }
            return (value, j - index)
        }

        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                if c == q {
                    quote = nil
                } else if q == "\"", c == "\\", i + 1 < chars.count, "$`\"\\\n".contains(chars[i + 1]) {
                    word.append(chars[i + 1])
                    i += 1
                } else if q == "\"", c == "$", let found = variable(at: i) {
                    word.append(found.value)
                    i += found.length
                    continue
                } else {
                    word.append(c)
                }
            } else if c.isWhitespace {
                if started { words.append(ScriptWord(text: word, bare: bare)) }
                word = ""
                bare = true
                started = false
            } else if c == "'" || c == "\"" {
                quote = c
                bare = false
                started = true
            } else if c == "\\", i + 1 < chars.count {
                word.append(chars[i + 1])
                bare = false
                started = true
                i += 1
            } else if c == "$", let found = variable(at: i) {
                word.append(found.value)
                started = true
                i += found.length
                continue
            } else if c == "~", !started, i + 1 == chars.count || chars[i + 1] == "/" || chars[i + 1].isWhitespace {
                word.append(home)
                started = true
            } else {
                word.append(c)
                started = true
            }
            i += 1
        }
        if started { words.append(ScriptWord(text: word, bare: bare)) }
        return words
    }

    /// Whether a simple command contains an unquoted pipe; builtins do not take part in
    /// pipelines, so such a step always goes to ios_system.
    public static func hasPipe(_ text: String) -> Bool {
        var quote: Character?
        var escaped = false
        for c in text {
            if escaped { escaped = false; continue }
            if let q = quote { if c == q { quote = nil } else if c == "\\" && q == "\"" { escaped = true }; continue }
            if c == "\\" { escaped = true } else if c == "'" || c == "\"" { quote = c } else if c == "|" { return true }
        }
        return false
    }
}
