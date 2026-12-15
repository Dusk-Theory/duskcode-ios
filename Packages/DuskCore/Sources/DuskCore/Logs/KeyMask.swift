// API keys, tokens and private keys found in text, so the logs never keep one (a port of
// the original's `text::keys`). A user may paste a key into a chat and a server may quote
// one in an error; every log line goes through `KeyMask.mask` first. Keys are found by
// their well-known prefixes and shapes only, so ordinary words, paths, hashes and ids stay
// as they are. The rules work on UTF-8 bytes; every prefix and alphabet is ASCII, so a span
// starts and ends on a character boundary.
import Foundation

public enum KeyMask {
    /// What stands for the hidden part of a key: the same length for every key, so its
    /// length is not shown either.
    public static let dots = String(repeating: "\u{2022}", count: 12)

    /// A key in a text: UTF-8 byte offsets, and how many of its first bytes stay visible.
    public struct Span: Equatable, Sendable {
        public let start: Int
        public let end: Int
        public let keep: Int
    }

    /// The keys in `text`, in order and apart. `growing` (a text still being written) holds
    /// a key-like token at the very end hidden until it is finished.
    public static func find(_ text: String, growing: Bool = false) -> [Span] {
        find(Array(text.utf8), growing: growing)
    }

    /// `text` with every key drawn as its first few characters and `dots`.
    public static func mask(_ text: String) -> String {
        let bytes = Array(text.utf8)
        let spans = find(bytes, growing: false)
        guard !spans.isEmpty else { return text }
        var shown: [UInt8] = []
        shown.reserveCapacity(bytes.count)
        var from = 0
        for span in spans {
            shown += bytes[from..<span.start]
            shown += bytes[span.start..<span.start + span.keep]
            shown += Array(dots.utf8)
            from = span.end
        }
        shown += bytes[from...]
        return String(decoding: shown, as: UTF8.self)
    }

    // MARK: Rules

    /// Characters of a key shown after its prefix while hidden.
    private static let shownAfterPrefix = 3
    /// The shortest random-looking value of a name such as `API_KEY` taken for a key.
    private static let minValue = 16
    /// Words that make a name one whose value is a secret.
    private static let secretNames = ["key", "token", "secret", "password", "passwd"]
    private static let pemBegin = Array("-----BEGIN ".utf8)
    private static let pemEnd = Array("-----END ".utf8)
    private static let pemDashes = Array("-----".utf8)

    private static func find(_ bytes: [UInt8], growing: Bool) -> [Span] {
        var spans: [Span] = []
        var at = 0
        while at < bytes.count {
            let token = startsToken(bytes, at) ? tokenAt(bytes, at, growing) : nil
            if let span = token ?? namedValue(bytes, at, growing) {
                at = max(span.end, at + 1)
                spans.append(span)
            } else {
                at += 1
            }
        }
        return spans
    }

    /// A token may start at `at`: not inside a word, a path, a base64 run or a dotted name,
    /// where a prefix such as `sk-` is only part of something else.
    private static func startsToken(_ bytes: [UInt8], _ at: Int) -> Bool {
        guard at > 0 else { return true }
        let before = bytes[at - 1]
        return !(isAlnum(before) || "_-+/\\.".utf8.contains(before))
    }

    private static func tokenAt(_ bytes: [UInt8], _ at: Int, _ growing: Bool) -> Span? {
        prefixed(bytes, at, growing) ?? jwt(bytes, at, growing) ?? pem(bytes, at) ?? bearer(bytes, at, growing)
    }

    private static func prefixed(_ bytes: [UInt8], _ at: Int, _ growing: Bool) -> Span? {
        guard let rule = prefixes.first(where: { starts(bytes, at, $0.literal) }) else { return nil }
        let body = at + rule.literal.count
        let end = run(bytes, body, rule.alphabet.contains)
        let visible = rule.literal.count + shownAfterPrefix
        if growing, end == bytes.count, end > body { return kept(at, end, visible) }
        let length = end - body
        let shaped = rule.exact ? length == rule.min : length >= rule.min
        let checked = switch rule.check {
        case .random: random(bytes[body..<end])
        case .digit: bytes[body..<end].contains(where: isDigit)
        }
        return shaped && checked ? kept(at, end, visible) : nil
    }

    /// A JSON web token: three base64url parts, the first two JSON objects (`eyJ`).
    private static func jwt(_ bytes: [UInt8], _ at: Int, _ growing: Bool) -> Span? {
        let minPart = 10
        let marker = Array("eyJ".utf8)
        guard starts(bytes, at, marker) else { return nil }
        let visible = marker.count + shownAfterPrefix
        let held = { (end: Int) -> Span? in growing && end == bytes.count ? kept(at, end, visible) : nil }
        let header = run(bytes, at, isURL)
        if header - at < minPart || byte(bytes, header) != UInt8(ascii: ".") { return held(header) }
        let payloadStart = header + 1
        if !starts(bytes, payloadStart, marker) { return held(payloadStart) }
        let payload = run(bytes, payloadStart, isURL)
        if payload - payloadStart < minPart || byte(bytes, payload) != UInt8(ascii: ".") { return held(payload) }
        let signature = run(bytes, payload + 1, isURL)
        return signature - payload > minPart ? kept(at, signature, visible) : held(signature)
    }

    /// A private key block, whole: from its BEGIN line to the end of its END line. A block
    /// with no END line (cut off, or still coming) runs as far as its base64 lines go.
    private static func pem(_ bytes: [UInt8], _ at: Int) -> Span? {
        guard starts(bytes, at, pemBegin) else { return nil }
        let labelStart = at + pemBegin.count
        guard let labelEnd = index(of: pemDashes, in: bytes, from: labelStart) else { return nil }
        let label = bytes[labelStart..<labelEnd]
        guard label.reversed().starts(with: Array("PRIVATE KEY".utf8).reversed()),
              !label.contains(UInt8(ascii: "\n")) else { return nil }
        let headerEnd = labelEnd + pemDashes.count
        let end: Int
        if let endStart = index(of: pemEnd, in: bytes, from: headerEnd) {
            let endLabel = endStart + pemEnd.count
            end = index(of: pemDashes, in: bytes, from: endLabel).map { $0 + pemDashes.count } ?? bytes.count
        } else {
            end = base64LinesEnd(bytes, headerEnd)
        }
        return kept(at, end, headerEnd - at)
    }

    /// Where the base64 lines after a PEM header stop: at the first line holding anything
    /// else, an empty line, or the end of the text.
    private static func base64LinesEnd(_ bytes: [UInt8], _ from: Int) -> Int {
        let base64 = { (c: UInt8) in isAlnum(c) || "+/=".utf8.contains(c) }
        let newline = { (c: UInt8) in c == UInt8(ascii: "\n") || c == UInt8(ascii: "\r") }
        var end = from
        var lineStart = from
        while true {
            if byte(bytes, lineStart) == UInt8(ascii: "\r") { lineStart += 1 }
            if byte(bytes, lineStart) == UInt8(ascii: "\n") { lineStart += 1 }
            let lineEnd = bytes[lineStart...].firstIndex(where: newline) ?? bytes.count
            let line = bytes[lineStart..<lineEnd]
            if line.isEmpty || !line.allSatisfy(base64) { return end }
            end = lineEnd
            if lineEnd == bytes.count { return end }
            lineStart = lineEnd
        }
    }

    /// The token after `Bearer `, as in an `Authorization` header.
    private static func bearer(_ bytes: [UInt8], _ at: Int, _ growing: Bool) -> Span? {
        let word = Array("bearer".utf8)
        guard at + word.count <= bytes.count,
              bytes[at..<at + word.count].map(lowercase).elementsEqual(word) else { return nil }
        var start = at + word.count
        guard isBlank(byte(bytes, start)) else { return nil }
        while isBlank(byte(bytes, start)) { start += 1 }
        guard start < bytes.count else { return nil }
        if let span = prefixed(bytes, start, growing) ?? jwt(bytes, start, growing) { return span }
        return value(bytes, from: start, growing)
    }

    /// The value of a name such as `API_KEY=…`, `"api_key": "…"` or `token: …`, found at the
    /// `=` or `:` between them, when the name says secret and the value looks random.
    private static func namedValue(_ bytes: [UInt8], _ at: Int, _ growing: Bool) -> Span? {
        let sign = bytes[at]
        guard sign == UInt8(ascii: "=") || sign == UInt8(ascii: ":") else { return nil }
        var nameEnd = at
        while nameEnd > 0, isBlank(bytes[nameEnd - 1]) { nameEnd -= 1 }
        if nameEnd > 0, isQuote(bytes[nameEnd - 1]) { nameEnd -= 1 }
        let nameStart = bytes[..<nameEnd].lastIndex { !(isAlnum($0) || "_-.".utf8.contains($0)) }.map { $0 + 1 } ?? 0
        let name = String(decoding: bytes[nameStart..<nameEnd].map(lowercase), as: UTF8.self)
        guard secretNames.contains(where: name.contains) else { return nil }
        var start = at + 1
        if sign == UInt8(ascii: "="), byte(bytes, start) == UInt8(ascii: "=") { return nil }
        while isBlank(byte(bytes, start)) { start += 1 }
        if isQuote(byte(bytes, start)) { start += 1 }
        guard start < bytes.count else { return nil }
        if let span = tokenAt(bytes, start, growing) { return span }
        if "/.~".utf8.contains(bytes[start]) { return nil }
        return value(bytes, from: start, growing)
    }

    /// A random-looking run of token characters from `start`, kept to its first three.
    private static func value(_ bytes: [UInt8], from start: Int, _ growing: Bool) -> Span? {
        let end = run(bytes, start, isTokenChar)
        let found = (growing && end == bytes.count && end > start)
            || (end - start >= minValue && random(bytes[start..<end]))
        return found ? kept(start, end, shownAfterPrefix) : nil
    }

    /// Whether a token looks generated rather than written: a long run without separators
    /// that mixes letters and digits, and either both cases, or several digits among several
    /// letters. Slugs such as `sk-implementation-plan-v2` and names with a year fail it.
    private static func random(_ body: ArraySlice<UInt8>) -> Bool {
        let digits = body.filter(isDigit).count
        let upper = body.filter(isUpper).count
        let lower = body.filter(isLower).count
        let mixedRun = body.split(whereSeparator: { !isAlnum($0) }).contains { run in
            run.count >= 8 && run.contains(where: isDigit) && run.contains(where: isAlpha)
        }
        return mixedRun && ((upper > 0 && lower > 0) || (digits >= 4 && upper + lower >= 4))
    }

    // MARK: Prefixes

    private enum Check: Sendable {
        /// What follows must look random.
        case random
        /// What follows must hold a digit (AWS ids are upper case only).
        case digit
    }

    /// What may follow a prefix.
    private enum Alphabet: Sendable {
        case url, alnum, alnumUnderscore, alnumDash, upperAlnum

        func contains(_ c: UInt8) -> Bool {
            switch self {
            case .url: isURL(c)
            case .alnum: isAlnum(c)
            case .alnumUnderscore: isAlnum(c) || c == UInt8(ascii: "_")
            case .alnumDash: isAlnumDash(c)
            case .upperAlnum: isUpper(c) || isDigit(c)
            }
        }
    }

    /// A known prefix and the shape of what follows it.
    private struct Prefix: Sendable {
        let literal: [UInt8]
        let alphabet: Alphabet
        /// The fewest characters after the prefix; with `exact`, exactly this many.
        let min: Int
        var exact = false
        var check = Check.random

        init(_ literal: String, _ alphabet: Alphabet, _ min: Int,
             exact: Bool = false, check: Check = .random) {
            self.literal = Array(literal.utf8)
            self.alphabet = alphabet
            self.min = min
            self.exact = exact
            self.check = check
        }
    }

    /// Longer literals first, so `sk-proj-` keeps its whole prefix visible.
    private static let prefixes: [Prefix] = [
        Prefix("sk-proj-", .url, 20), Prefix("sk-svcacct-", .url, 20), Prefix("sk-admin-", .url, 20),
        Prefix("sk-ant-", .url, 20), Prefix("sk-or-", .url, 20), Prefix("sk-", .url, 20),
        Prefix("sk_live_", .alnum, 16), Prefix("sk_test_", .alnum, 16), Prefix("rk_live_", .alnum, 16),
        Prefix("rk_test_", .alnum, 16), Prefix("pk_live_", .alnum, 16), Prefix("github_pat_", .alnumUnderscore, 22),
        Prefix("ghp_", .alnum, 30), Prefix("gho_", .alnum, 30), Prefix("ghu_", .alnum, 30),
        Prefix("ghs_", .alnum, 30), Prefix("ghr_", .alnum, 30), Prefix("glpat-", .url, 20),
        Prefix("xoxb-", .alnumDash, 20), Prefix("xoxp-", .alnumDash, 20), Prefix("xapp-", .alnumDash, 20),
        Prefix("AKIA", .upperAlnum, 16, exact: true, check: .digit),
        Prefix("ASIA", .upperAlnum, 16, exact: true, check: .digit),
        Prefix("AIza", .url, 35, exact: true),
        Prefix("hf_", .alnum, 30), Prefix("nvapi-", .url, 20), Prefix("gsk_", .alnum, 20), Prefix("r8_", .alnum, 20),
    ]

    // MARK: Bytes

    private static func isDigit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }
    private static func isUpper(_ c: UInt8) -> Bool { (0x41...0x5A).contains(c) }
    private static func isLower(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c) }
    private static func isAlpha(_ c: UInt8) -> Bool { isUpper(c) || isLower(c) }
    private static func isAlnum(_ c: UInt8) -> Bool { isAlpha(c) || isDigit(c) }
    /// Letters, digits, `_` and `-`: the alphabet of most keys.
    private static func isURL(_ c: UInt8) -> Bool { isAlnum(c) || c == UInt8(ascii: "_") || c == UInt8(ascii: "-") }
    private static func isAlnumDash(_ c: UInt8) -> Bool { isAlnum(c) || c == UInt8(ascii: "-") }
    /// What a token after `Bearer` or a named value may hold: base64 and URL-safe characters.
    private static func isTokenChar(_ c: UInt8) -> Bool { isAlnum(c) || "_-.~+/=".utf8.contains(c) }
    private static func isBlank(_ c: UInt8?) -> Bool { c == UInt8(ascii: " ") || c == UInt8(ascii: "\t") }
    private static func isQuote(_ c: UInt8?) -> Bool { c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") }
    private static func lowercase(_ c: UInt8) -> UInt8 { isUpper(c) ? c + 0x20 : c }

    private static func byte(_ bytes: [UInt8], _ at: Int) -> UInt8? { at < bytes.count ? bytes[at] : nil }

    private static func starts(_ bytes: [UInt8], _ at: Int, _ literal: [UInt8]) -> Bool {
        at + literal.count <= bytes.count && bytes[at..<at + literal.count].elementsEqual(literal)
    }

    /// The end of the run of `alphabet` that starts at `from`.
    private static func run(_ bytes: [UInt8], _ from: Int, _ alphabet: (UInt8) -> Bool) -> Int {
        guard from < bytes.count else { return bytes.count }
        return bytes[from...].firstIndex { !alphabet($0) } ?? bytes.count
    }

    /// Where `needle` first starts at or after `from`.
    private static func index(of needle: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
        guard from + needle.count <= bytes.count else { return nil }
        return (from...bytes.count - needle.count).first { starts(bytes, $0, needle) }
    }

    private static func kept(_ start: Int, _ end: Int, _ visible: Int) -> Span {
        Span(start: start, end: end, keep: min(visible, end - start))
    }
}
