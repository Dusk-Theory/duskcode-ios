// HTML into Markdown for the model (web_fetch): headings, paragraphs, lists, quotes, code,
// tables, links and images, without scripts, styles, navigation or forms. One forward pass
// over the bytes with no backtracking, so the time is linear in the input and the output is
// capped; malformed HTML degrades to text, it never fails. Not a browser: no DOM, no CSS.
import Foundation

public struct HTMLDocument: Sendable, Equatable {
    public var title: String?
    public var markdown: String
}

public enum HTMLText {
    /// The most characters of Markdown made from one page.
    public static let maxOutput = 400_000

    /// Text that never shows: its content is skipped up to the matching end tag.
    static let rawText: Set<String> = ["script", "style", "noscript", "template", "svg", "math", "iframe", "object",
                                       "canvas", "textarea", "select"]
    /// Page chrome: hidden with everything inside.
    static let chrome: Set<String> = ["nav", "aside", "footer", "form", "button", "dialog", "menu"]
    static let voids: Set<String> = ["br", "hr", "img", "input", "meta", "link", "area", "base", "col", "embed",
                                     "source", "track", "wbr", "param"]

    /// `html` as Markdown; relative links resolve against `base`, and only http(s) links and
    /// https images are kept.
    public static func markdown(_ html: String, base: URL?) -> HTMLDocument {
        let bytes = Array(html.utf8)
        var writer = MarkdownWriter(base: base, limit: maxOutput)
        var title: String?
        var i = 0
        while i < bytes.count, !writer.full {
            guard bytes[i] == UInt8(ascii: "<") else {
                let end = bytes[i...].firstIndex(of: UInt8(ascii: "<")) ?? bytes.count
                writer.text(Entities.decode(String(decoding: bytes[i..<end], as: UTF8.self)))
                i = end
                continue
            }
            if starts(bytes, i, "<!--") {
                i = find(bytes, Array("-->".utf8), from: i + 4).map { $0 + 3 } ?? bytes.count
                continue
            }
            let next = i + 1 < bytes.count ? bytes[i + 1] : 0
            if next == UInt8(ascii: "!") || next == UInt8(ascii: "?") {
                i = (bytes[i...].firstIndex(of: UInt8(ascii: ">")) ?? bytes.count - 1) + 1
                continue
            }
            guard let tag = Tag.parse(bytes, at: i) else {
                writer.text("<")
                i += 1
                continue
            }
            i = tag.end
            if tag.closing {
                writer.close(tag.name)
            } else if rawText.contains(tag.name) || tag.name == "title" {
                let close = find(bytes, Array("</\(tag.name)".utf8), from: i, caseInsensitive: true) ?? bytes.count
                if tag.name == "title", title == nil {
                    let text = Entities.decode(String(decoding: bytes[i..<close], as: UTF8.self))
                    title = String(MarkdownWriter.collapse(text).trimmingCharacters(in: .whitespaces).prefix(300))
                }
                i = close < bytes.count ? (bytes[close...].firstIndex(of: UInt8(ascii: ">")) ?? bytes.count - 1) + 1 : close
            } else {
                writer.open(tag.name, tag.attributes, selfClosing: tag.selfClosing || voids.contains(tag.name))
            }
        }
        return HTMLDocument(title: title.flatMap { $0.isEmpty ? nil : $0 }, markdown: writer.finish())
    }

    static func starts(_ bytes: [UInt8], _ at: Int, _ prefix: String) -> Bool {
        let prefix = Array(prefix.utf8)
        return at + prefix.count <= bytes.count && Array(bytes[at..<at + prefix.count]) == prefix
    }

    /// The first index of `needle` at or after `from`; ASCII case folded when asked.
    static func find(_ bytes: [UInt8], _ needle: [UInt8], from: Int, caseInsensitive: Bool = false) -> Int? {
        guard let first = needle.first, needle.count <= bytes.count else { return nil }
        func fold(_ b: UInt8) -> UInt8 { caseInsensitive && (65...90).contains(b) ? b + 32 : b }
        var i = from
        while i + needle.count <= bytes.count {
            if fold(bytes[i]) == first {
                var j = 1
                while j < needle.count, fold(bytes[i + j]) == fold(needle[j]) { j += 1 }
                if j == needle.count { return i }
            }
            i += 1
        }
        return nil
    }
}

/// A start or end tag with the few attributes the writer uses.
struct Tag {
    var name: String
    var closing: Bool
    var selfClosing: Bool
    var attributes: [String: String]
    /// The index after `>`.
    var end: Int

    static let kept: Set<String> = ["href", "src", "alt", "title", "start", "class"]

    static func parse(_ bytes: [UInt8], at start: Int) -> Tag? {
        var i = start + 1
        let closing = i < bytes.count && bytes[i] == UInt8(ascii: "/")
        if closing { i += 1 }
        let nameStart = i
        while i < bytes.count, isNameByte(bytes[i]), i - nameStart < 32 { i += 1 }
        guard i > nameStart, isLetter(bytes[nameStart]) else { return nil }
        let name = String(decoding: bytes[nameStart..<i], as: UTF8.self).lowercased()
        var attributes: [String: String] = [:]
        var selfClosing = false
        while i < bytes.count {
            let b = bytes[i]
            if b == UInt8(ascii: ">") { return Tag(name: name, closing: closing, selfClosing: selfClosing, attributes: attributes, end: i + 1) }
            if b == UInt8(ascii: "/") { selfClosing = true; i += 1; continue }
            if isSpace(b) { i += 1; continue }
            selfClosing = false
            let keyStart = i
            while i < bytes.count, !isSpace(bytes[i]), ![UInt8(ascii: "="), UInt8(ascii: ">"), UInt8(ascii: "/")].contains(bytes[i]) { i += 1 }
            let key = String(decoding: bytes[keyStart..<i].prefix(64), as: UTF8.self).lowercased()
            while i < bytes.count, isSpace(bytes[i]) { i += 1 }
            var value = ""
            if i < bytes.count, bytes[i] == UInt8(ascii: "=") {
                i += 1
                while i < bytes.count, isSpace(bytes[i]) { i += 1 }
                let valueStart: Int
                let valueEnd: Int
                if i < bytes.count, bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") {
                    let quote = bytes[i]
                    valueStart = i + 1
                    valueEnd = bytes[valueStart...].firstIndex(of: quote) ?? bytes.count
                    i = min(valueEnd + 1, bytes.count)
                } else {
                    valueStart = i
                    while i < bytes.count, !isSpace(bytes[i]), bytes[i] != UInt8(ascii: ">") { i += 1 }
                    valueEnd = i
                }
                if kept.contains(key) {
                    value = Entities.decode(String(decoding: bytes[valueStart..<min(valueEnd, valueStart + 4096)], as: UTF8.self))
                }
            }
            if kept.contains(key), attributes[key] == nil { attributes[key] = value }
        }
        return nil
    }

    private static func isLetter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
    private static func isNameByte(_ b: UInt8) -> Bool { isLetter(b) || (48...57).contains(b) || b == UInt8(ascii: "-") }
    private static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C }
}

/// Character references in text and attribute values.
enum Entities {
    static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ensp": " ", "emsp": " ",
        "thinsp": " ", "mdash": "—", "ndash": "–", "hellip": "…", "laquo": "«", "raquo": "»", "lsquo": "‘",
        "rsquo": "’", "ldquo": "“", "rdquo": "”", "bdquo": "„", "copy": "©", "reg": "®", "trade": "™",
        "deg": "°", "middot": "·", "bull": "•", "times": "×", "divide": "÷", "euro": "€", "pound": "£",
        "yen": "¥", "cent": "¢", "sect": "§", "para": "¶", "plusmn": "±", "larr": "←", "rarr": "→",
        "uarr": "↑", "darr": "↓", "shy": "",
    ]

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semicolon = after.prefix(12).firstIndex(of: ";"), let value = reference(after[..<semicolon]) {
                result += value
                rest = after[after.index(after: semicolon)...]
            } else {
                result += "&"
                rest = after
            }
        }
        return result + rest
    }

    private static func reference(_ name: Substring) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let code, code != 0, let scalar = Unicode.Scalar(code) else { return "\u{FFFD}" }
            return String(Character(scalar))
        }
        return named[String(name)]
    }
}
