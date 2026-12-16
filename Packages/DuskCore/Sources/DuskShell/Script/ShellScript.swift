// The command line of the built-in environment. ios_system runs one simple command at a
// time (with pipes and redirections) but has no shell: no lists, `exit`, `test` or
// `printf`. This file splits a command line into the list sh would run (`;`, newlines,
// `&&`, `||`) and into words; Builtins.swift provides the few builtins that only a shell
// can have. Everything else goes to ios_system unchanged.
//
// The parser reads Unicode scalars, not Characters, as sh reads bytes: a quote or an operator
// followed by a combining mark is one Character to Swift, and reading Characters would
// split the line where sh does not.
import Foundation

/// One simple command of a list and the operator that joins it to the previous one.
public struct ScriptStep: Equatable, Sendable {
    /// `;` or a newline (`always`), `&&` (`and`: only after success) or `||` (`or`: only
    /// after failure).
    public enum Join: Equatable, Sendable { case always, and, or }
    /// How the step follows the previous one; the first step is `always`.
    public internal(set) var join: Join
    /// The step as written, quotes kept, surrounding blanks trimmed; never empty.
    public internal(set) var text: String
}

/// A word after quote removal. `bare` is false when any part of it was quoted, so `'>'`
/// stays an argument while `>` is a redirection.
public struct ScriptWord: Equatable, Sendable {
    /// The word with quotes removed and variables expanded.
    public internal(set) var text: String
    /// No part of the word was quoted or escaped.
    public internal(set) var bare: Bool
}

/// What `sh` runs as a list of its own: a script file (a path as written, relative to the
/// working directory) or the text of `sh -c`.
public enum Subshell: Equatable, Sendable {
    case file(String)
    case text(String)
}

/// The list and word rules of the built-in environment's command line.
public enum ShellScript {
    /// Split at unquoted `;`, newlines, `&&` and `||`. Comments (`#` at the start of a
    /// word) are dropped. Empty steps are skipped.
    public static func steps(_ line: String) -> [ScriptStep] {
        var steps: [ScriptStep] = []
        var current = String.UnicodeScalarView()
        var join = ScriptStep.Join.always
        var quote: Unicode.Scalar?
        var escaped = false
        var comment = false
        let chars = Array(line.unicodeScalars)
        var i = 0

        func flush(_ next: ScriptStep.Join) {
            let text = String(current).trimmingCharacters(in: .whitespaces)
            current = String.UnicodeScalarView()
            // A newline (or a comment) right after && or || continues the list, as in sh:
            // the pending operator joins the next command.
            if text.isEmpty && next == .always { return }
            if !text.isEmpty { steps.append(ScriptStep(join: join, text: text)) }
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
            } else if c == "#" && (current.isEmpty || current.last?.properties.isWhitespace == true) {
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
        var word = String.UnicodeScalarView()
        var bare = true
        var started = false
        var quote: Unicode.Scalar?
        let chars = Array(text.unicodeScalars)
        var i = 0

        func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
            let character = Character(scalar)
            return character.isLetter || character.isNumber || scalar == "_"
        }

        func variable(at index: Int) -> (value: String, length: Int)? {
            guard index + 1 < chars.count else { return nil }
            if chars[index + 1] == "?" { return (String(status), 2) }
            var name = String.UnicodeScalarView()
            var j = index + 1
            let braced = chars[j] == "{"
            if braced { j += 1 }
            while j < chars.count, isNameScalar(chars[j]) {
                name.append(chars[j])
                j += 1
            }
            if braced {
                guard j < chars.count, chars[j] == "}" else { return nil }
                j += 1
            }
            guard !name.isEmpty else { return nil }
            let value: String
            switch String(name) {
            case "HOME": value = home
            case "PWD": value = pwd
            default: value = ProcessInfo.processInfo.environment[String(name)] ?? ""
            }
            return (value, j - index)
        }

        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                if c == q {
                    quote = nil
                } else if q == "\"", c == "\\", i + 1 < chars.count, "$`\"\\\n".unicodeScalars.contains(chars[i + 1]) {
                    word.append(chars[i + 1])
                    i += 1
                } else if q == "\"", c == "$", let found = variable(at: i) {
                    word.append(contentsOf: found.value.unicodeScalars)
                    i += found.length
                    continue
                } else {
                    word.append(c)
                }
            } else if c.properties.isWhitespace {
                if started { words.append(ScriptWord(text: String(word), bare: bare)) }
                word = String.UnicodeScalarView()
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
                word.append(contentsOf: found.value.unicodeScalars)
                started = true
                i += found.length
                continue
            } else if c == "~", !started, i + 1 == chars.count || chars[i + 1] == "/" || chars[i + 1].properties.isWhitespace {
                word.append(contentsOf: home.unicodeScalars)
                started = true
            } else {
                word.append(c)
                started = true
            }
            i += 1
        }
        if started { words.append(ScriptWord(text: String(word), bare: bare)) }
        return words
    }

    /// `sh FILE [ARG…]` or `sh -c TEXT [NAME ARG…]` as the words of one simple command: what
    /// the built-in shell runs as a list of its own (ios_system has no `sh` for a file).
    /// nil for anything else: other options, redirections (`>`, `<`, `2>&1`), or a quoted
    /// `sh`. The arguments after the file or text are not passed on: there are no
    /// positional parameters.
    public static func subshell(_ words: [ScriptWord]) -> Subshell? {
        guard words.count >= 2, words[0].bare, words[0].text == "sh" else { return nil }
        let redirects = words.contains { word in
            word.bare && (word.text.contains("<") || word.text.contains(">"))
        }
        guard !redirects else { return nil }
        if words[1].bare, words[1].text == "-c" {
            return words.count >= 3 ? .text(words[2].text) : nil
        }
        return words[1].text.hasPrefix("-") ? nil : .file(words[1].text)
    }

    /// Whether a simple command contains an unquoted pipe; builtins do not take part in
    /// pipelines, so such a step always goes to ios_system.
    public static func hasPipe(_ text: String) -> Bool {
        var quote: Unicode.Scalar?
        var escaped = false
        for c in text.unicodeScalars {
            if escaped { escaped = false; continue }
            if let q = quote { if c == q { quote = nil } else if c == "\\" && q == "\"" { escaped = true }; continue }
            if c == "\\" { escaped = true } else if c == "'" || c == "\"" { quote = c } else if c == "|" { return true }
        }
        return false
    }
}
