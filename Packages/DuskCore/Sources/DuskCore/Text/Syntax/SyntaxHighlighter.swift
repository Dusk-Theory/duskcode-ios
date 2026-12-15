// Bounded, dependency-free syntax colouring for code blocks and diffs in answers.
import Foundation

/// The colour class of a run of code.
public enum SyntaxToken: String, Sendable, Equatable, CaseIterable {
    case plain, keyword, function, type, string, number, comment, `operator`
    case added, removed, hunk   // diff lines
}

/// A run of source text with one token. Joining all segments gives back the input.
public struct SyntaxSegment: Sendable, Equatable {
    public var text: String
    public var token: SyntaxToken

    public init(text: String, token: SyntaxToken) {
        self.text = text
        self.token = token
    }
}

/// Lexes untrusted model output on the main thread, so the cost is bounded: one forward pass
/// over the UTF-8 bytes, no regular expressions, no backtracking, no recursion, and a hard cap
/// on the input size.
public enum SyntaxHighlighter {
    /// Inputs longer than this many UTF-8 bytes are coloured only up to the cap; the rest is one plain segment.
    public static let maxInput = 65_536

    /// The language a fence info string names, nil when unknown ("Swift", "sh", "TSX" … → canonical id).
    public static func language(_ fence: String) -> String? {
        // Only the leading word matters; looking at a short prefix keeps hostile info strings cheap.
        let head = fence.prefix(64).drop { $0 == "{" || $0 == "." || $0.isWhitespace }
        let word = head.prefix { !$0.isWhitespace && $0 != "{" && $0 != "}" && $0 != "," }
        var key = word.lowercased()
        if key.hasPrefix("language-") { key.removeFirst("language-".count) }
        return key.isEmpty ? nil : SyntaxLanguages.canonicalID(forAlias: key)
    }

    /// Segments covering `code` in order: joining their `text` gives back `code` exactly. Adjacent segments never share a token. Unknown or empty language → a generic lexer (strings, numbers, `//` `#` `/* */` comments).
    public static func segments(_ code: String, language: String) -> [SyntaxSegment] {
        guard !code.isEmpty else { return [] }
        let (head, tail) = splitAtCap(code)
        let spec = SyntaxLanguages.spec(forID: Self.language(language))
        var lexer = SyntaxLexer(bytes: Array(head.utf8), spec: spec)
        var result = lexer.run()
        if !tail.isEmpty {
            if let last = result.last, last.token == .plain {
                result[result.count - 1].text += String(tail)
            } else {
                result.append(SyntaxSegment(text: String(tail), token: .plain))
            }
        }
        return result
    }

    /// Cuts at a `Character` boundary so no grapheme or CRLF pair is split.
    private static func splitAtCap(_ code: String) -> (head: Substring, tail: Substring) {
        guard code.utf8.count > maxInput else { return (code[...], "") }
        var index = code.startIndex
        var used = 0
        while index < code.endIndex {
            let next = code.index(after: index)
            let length = code.utf8.distance(from: index, to: next)
            if used + length > maxInput { break }
            used += length
            index = next
        }
        return (code[..<index], code[index...])
    }
}

/// The shared engine. Every token is found by looking at the bytes from its first byte forward;
/// each byte is consumed once, and the few look-aheads (call paren, YAML colon) are capped.
/// Cuts only happen at ASCII bytes or at the end, so multi-byte characters are never split.
struct SyntaxLexer {
    private let b: [UInt8]
    private let n: Int
    private let spec: LanguageSpec
    private let lineMarkers: [[UInt8]]
    private let diffMarkers: [[UInt8]]

    private var out: [SyntaxSegment] = []
    private var runStart = 0
    private var runEnd = 0
    private var runToken = SyntaxToken.plain

    init(bytes: [UInt8], spec: LanguageSpec) {
        b = bytes
        n = bytes.count
        self.spec = spec
        lineMarkers = spec.lineComments.map { Array($0.utf8) }
        diffMarkers = SyntaxLanguages.diffHeaderPrefixes.map { Array($0.utf8) }
    }

    mutating func run() -> [SyntaxSegment] {
        var i = 0
        while i < n {
            let (token, end) = spec.mode == .diff ? diffLine(at: i) : lex(at: i)
            let stop = max(end, i + 1)
            emit(token, to: stop)
            i = stop
        }
        flush()
        return out
    }

    // MARK: Output

    /// Extends the pending run when the token repeats, so adjacent segments never share a token.
    private mutating func emit(_ token: SyntaxToken, to end: Int) {
        guard end > runEnd else { return }
        if runEnd > runStart && token == runToken {
            runEnd = end
            return
        }
        flush()
        runStart = runEnd
        runEnd = end
        runToken = token
    }

    private mutating func flush() {
        guard runEnd > runStart else { return }
        out.append(SyntaxSegment(text: String(decoding: b[runStart..<runEnd], as: UTF8.self), token: runToken))
    }

    // MARK: Diff

    /// One whole line, newline included.
    private func diffLine(at i: Int) -> (SyntaxToken, Int) {
        var end = i
        while end < n && b[end] != Byte.lf { end += 1 }
        if end < n { end += 1 }
        if diffMarkers.contains(where: { has($0, at: i) }) { return (.hunk, end) }
        switch b[i] {
        case Byte.plus: return (.added, end)
        case Byte.minus: return (.removed, end)
        default: return (.plain, end)
        }
    }

    // MARK: Code

    private func lex(at i: Int) -> (SyntaxToken, Int) {
        let c = b[i]
        if let end = commentEnd(at: i, c) { return (.comment, end) }
        if spec.quotes[c] {
            if c == Byte.apostrophe {
                if spec.rustLifetimes, let end = lifetimeEnd(at: i) { return (.type, end) }
                if spec.strictApostrophe, i > 0, Byte.isAlnum(b[i - 1]) { return (.plain, i + 1) }
            }
            return (.string, stringEnd(at: i, c))
        }
        if Byte.isDigit(c) || (spec.negativeNumbers && c == Byte.minus && i + 1 < n && Byte.isDigit(b[i + 1])) {
            return (.number, numberEnd(at: i))
        }
        if c == Byte.dollar && spec.shellVars {
            let end = shellVarEnd(at: i)
            return (end > i + 1 ? .type : .plain, end)
        }
        if c == Byte.hash && spec.preprocessor, let end = directiveEnd(at: i) { return (.keyword, end) }
        if isIdentStart(c) { return identifier(at: i) }
        if spec.operators[c] { return (.operator, i + 1) }
        return (.plain, i + 1)
    }

    private func has(_ marker: [UInt8], at i: Int) -> Bool {
        guard i + marker.count <= n else { return false }
        for k in 0..<marker.count where b[i + k] != marker[k] { return false }
        return true
    }

    private func lineEnd(from i: Int) -> Int {
        var j = i
        while j < n && b[j] != Byte.lf && b[j] != Byte.cr { j += 1 }
        return j
    }

    private func commentEnd(at i: Int, _ c: UInt8) -> Int? {
        for marker in lineMarkers where marker[0] == c && has(marker, at: i) {
            if c == Byte.hash && spec.hashNeedsBoundary && i > 0 && !Byte.isSeparator(b[i - 1]) { continue }
            if c == Byte.slash && i > 0 && b[i - 1] == Byte.colon { continue }   // URL scheme, not a comment
            return lineEnd(from: i)
        }
        guard spec.blockComments, c == Byte.slash, i + 1 < n, b[i + 1] == Byte.star else { return nil }
        var j = i + 2
        while j + 1 < n {
            if b[j] == Byte.star && b[j + 1] == Byte.slash { return j + 2 }
            j += 1
        }
        return n
    }

    /// Ends at the closing quote, at the line break (unterminated) or at the end of input.
    private func stringEnd(at i: Int, _ q: UInt8) -> Int {
        let raw = spec.rawQuotes[q]
        if spec.tripleQuotes[q], i + 2 < n, b[i + 1] == q, b[i + 2] == q {
            var j = i + 3
            while j < n {
                if b[j] == Byte.backslash && !raw { j += 2; continue }
                if b[j] == q && j + 2 < n && b[j + 1] == q && b[j + 2] == q { return j + 3 }
                j += 1
            }
            return n
        }
        let multiline = spec.multilineQuotes[q]
        var j = i + 1
        while j < n {
            let d = b[j]
            if d == q { return j + 1 }
            if d == Byte.backslash && !raw && j + 1 < n && (multiline || (b[j + 1] != Byte.lf && b[j + 1] != Byte.cr)) {
                j += 2
                continue
            }
            if !multiline && (d == Byte.lf || d == Byte.cr) { return j }
            j += 1
        }
        return n
    }

    /// `'a` in Rust is a lifetime unless a closing quote makes it a char literal.
    private func lifetimeEnd(at i: Int) -> Int? {
        guard i + 1 < n, isIdentStart(b[i + 1]), !(i + 2 < n && b[i + 2] == Byte.apostrophe) else { return nil }
        var j = i + 2
        while j < n && isIdentPart(b[j]) { j += 1 }
        return j
    }

    private func numberEnd(at i: Int) -> Int {
        var j = i
        if b[j] == Byte.minus { j += 1 }
        var prefixed = false
        if b[j] == Byte.zero, j + 1 < n, [Byte.lowerX, Byte.upperX, Byte.lowerB, Byte.upperB, Byte.lowerO, Byte.upperO].contains(b[j + 1]) {
            prefixed = true
            j += 2
        }
        while j < n {
            let d = b[j]
            if Byte.isAlnum(d) || d == Byte.underscore {
                let exponent = d == Byte.lowerE || d == Byte.upperE
                if !prefixed && exponent && j + 2 < n && (b[j + 1] == Byte.plus || b[j + 1] == Byte.minus) && Byte.isDigit(b[j + 2]) {
                    j += 3
                } else {
                    j += 1
                }
            } else if d == Byte.dot && j + 1 < n && Byte.isDigit(b[j + 1]) {
                j += 2
            } else {
                break
            }
        }
        return j
    }

    /// `$NAME`, `${…}` and the one-character specials; a lone `$` stays plain.
    private func shellVarEnd(at i: Int) -> Int {
        guard i + 1 < n else { return i + 1 }
        let next = b[i + 1]
        if next == Byte.openBrace {
            var j = i + 2
            while j < n && j < i + 256 {
                let d = b[j]
                if d == Byte.closeBrace { return j + 1 }
                if d == Byte.dollar || d == Byte.openBrace || d == Byte.lf || d == Byte.cr || d == Byte.space || d == Byte.quote || d == Byte.apostrophe { break }
                j += 1
            }
            return i + 1
        }
        if Byte.isAlpha(next) || next == Byte.underscore {
            var j = i + 2
            while j < n && (Byte.isAlnum(b[j]) || b[j] == Byte.underscore) { j += 1 }
            return j
        }
        if Byte.isDigit(next) || "?@#*$!-".utf8.contains(next) { return i + 2 }
        return i + 1
    }

    /// `#include`, `#if` … at the start of a line.
    private func directiveEnd(at i: Int) -> Int? {
        var k = i - 1
        var back = 0
        while k >= 0 && back < 32 && (b[k] == Byte.space || b[k] == Byte.tab) { k -= 1; back += 1 }
        guard k < 0 || b[k] == Byte.lf || b[k] == Byte.cr else { return nil }
        var j = i + 1
        var skipped = 0
        while j < n && skipped < 8 && (b[j] == Byte.space || b[j] == Byte.tab) { j += 1; skipped += 1 }
        let nameStart = j
        while j < n && Byte.isAlpha(b[j]) { j += 1 }
        return j > nameStart ? j : nil
    }

    // MARK: Identifiers

    private func isIdentStart(_ c: UInt8) -> Bool {
        Byte.isAlpha(c) || c == Byte.underscore || c >= 0x80 || spec.identStartExtra[c]
    }

    private func isIdentPart(_ c: UInt8) -> Bool {
        Byte.isAlnum(c) || c == Byte.underscore || c >= 0x80 || spec.identStartExtra[c] || spec.identExtra[c]
    }

    private func identifier(at i: Int) -> (SyntaxToken, Int) {
        var j = i + 1
        while j < n && isIdentPart(b[j]) { j += 1 }
        if spec.yamlKeys && j < n && b[j] == Byte.colon && (j + 1 == n || Byte.isBlank(b[j + 1]) || b[j + 1] == Byte.lf || b[j + 1] == Byte.cr) {
            return (.function, j)
        }
        guard j - i <= 64 else { return (.plain, j) }   // no table lookup for absurd words
        var word = String(decoding: b[i..<j], as: UTF8.self)
        if spec.caseInsensitive { word = word.lowercased() }
        if spec.keywords.contains(word) { return (.keyword, j) }
        if spec.types.contains(word) { return (.type, j) }
        let isCall = spec.calls && callFollows(j)
        if spec.capitalizedTypes && Byte.isUpper(b[i]) {
            return (spec.pascalCalls && isCall ? .function : .type, j)
        }
        return (isCall ? .function : .plain, j)
    }

    /// Optional blanks (at most 8), then `(`; Rust macros take `!` and any opening bracket instead.
    private func callFollows(_ j: Int) -> Bool {
        if spec.macros && j + 1 < n && b[j] == Byte.bang {
            return b[j + 1] == Byte.openParen || b[j + 1] == UInt8(ascii: "[") || b[j + 1] == Byte.openBrace
        }
        var k = j
        var skipped = 0
        while k < n && skipped < 8 && Byte.isBlank(b[k]) { k += 1; skipped += 1 }
        return k < n && b[k] == Byte.openParen
    }
}

/// ASCII byte constants and classes used by the lexer.
private enum Byte {
    static let tab = UInt8(ascii: "\t"), lf = UInt8(ascii: "\n"), cr = UInt8(ascii: "\r")
    static let space = UInt8(ascii: " "), bang = UInt8(ascii: "!"), quote = UInt8(ascii: "\"")
    static let hash = UInt8(ascii: "#"), dollar = UInt8(ascii: "$"), apostrophe = UInt8(ascii: "'")
    static let openParen = UInt8(ascii: "("), star = UInt8(ascii: "*"), plus = UInt8(ascii: "+")
    static let minus = UInt8(ascii: "-"), dot = UInt8(ascii: "."), slash = UInt8(ascii: "/")
    static let zero = UInt8(ascii: "0"), colon = UInt8(ascii: ":"), backslash = UInt8(ascii: "\\")
    static let underscore = UInt8(ascii: "_"), openBrace = UInt8(ascii: "{"), closeBrace = UInt8(ascii: "}")
    static let lowerX = UInt8(ascii: "x"), upperX = UInt8(ascii: "X")
    static let lowerB = UInt8(ascii: "b"), upperB = UInt8(ascii: "B")
    static let lowerO = UInt8(ascii: "o"), upperO = UInt8(ascii: "O")
    static let lowerE = UInt8(ascii: "e"), upperE = UInt8(ascii: "E")

    static func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }
    static func isUpper(_ c: UInt8) -> Bool { c >= 0x41 && c <= 0x5A }
    static func isAlpha(_ c: UInt8) -> Bool { isUpper(c) || (c >= 0x61 && c <= 0x7A) }
    static func isAlnum(_ c: UInt8) -> Bool { isAlpha(c) || isDigit(c) }
    static func isBlank(_ c: UInt8) -> Bool { c == space || c == tab }
    /// Where a `#` may open a comment in shell and YAML.
    static func isSeparator(_ c: UInt8) -> Bool {
        isBlank(c) || c == lf || c == cr || c == UInt8(ascii: ";") || c == UInt8(ascii: "(") || c == UInt8(ascii: "|") || c == UInt8(ascii: "&")
    }
}
