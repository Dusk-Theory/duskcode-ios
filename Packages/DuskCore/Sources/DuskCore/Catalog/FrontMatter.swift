// The front matter of SKILL.md and AGENT.md: the block between the first two `---` lines.
// It is read as the small part of YAML these files use (scalars, quoted text, block and
// flow lists, folded and literal text), not as YAML in general: the text comes from files
// the user imported, so the reader is bounded and runs nothing.
import Foundation

/// One value of the front matter.
public enum FrontValue: Sendable, Equatable {
    case text(String)
    case list([String])
    /// A nested map or anything else this reader does not take; fine for a key nobody
    /// reads (`metadata:` of other tools), an error for one a node uses.
    case other
}

/// A node file split into its front matter and its body.
public struct FrontMatter: Sendable, Equatable {
    public let values: [String: FrontValue]
    /// The text after the closing `---`, trimmed.
    public let body: String

    /// The most bytes of the front matter block, keys and list items.
    static let maxBytes = 16 * 1024
    static let maxKeys = 64
    static let maxItems = 64

    /// `dusk.node_front_matter` when the text does not start with a `---` block that reads.
    public init(_ text: String) throws {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" || first == "\u{FEFF}---",
              let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { throw DuskError.nodeFrontMatter }
        let block = lines[1..<close].map(String.init)
        guard block.reduce(0, { $0 + $1.utf8.count + 1 }) <= Self.maxBytes else { throw DuskError.nodeFrontMatter }
        values = try Self.read(block)
        body = lines[(close + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Accessors for the keys a node uses

    /// The text of `key`; nil when it is missing. A list or a map is an error.
    func text(_ key: String) throws -> String? {
        switch values[key] {
        case nil: nil
        case let .text(text): text
        default: throw DuskError.nodeFrontMatter
        }
    }

    /// The items of `key`; a single text counts as one item, "" as none.
    func list(_ key: String) throws -> [String]? {
        switch values[key] {
        case nil: nil
        case let .list(items): items
        case let .text(text): text.isBlank ? [] : [text]
        case .other: throw DuskError.nodeFrontMatter
        }
    }

    /// `true`/`false` (and `yes`/`no`) of `key`.
    func flag(_ key: String) throws -> Bool? {
        guard let text = try text(key) else { return nil }
        switch text.lowercased() {
        case "true", "yes": return true
        case "false", "no": return false
        default: throw DuskError.nodeFrontMatter
        }
    }

    /// The lines of every key of `text`'s front matter not in `keys`, each with the
    /// indented lines under it, as written: what a writer that knows only `keys` keeps
    /// untouched. [] for text without a front matter block.
    static func lines(of text: String, besides keys: Set<String>) -> [String] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        guard let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return [] }
        var kept: [String] = []
        var keeping = false
        for line in lines[1..<close].map(String.init) {
            if let lead = line.first, !lead.isWhitespace {
                let key = line.firstIndex(of: ":").map { String(line[..<$0]) }
                keeping = !line.hasPrefix("#") && key.map { !keys.contains($0) } == true
            }
            if keeping { kept.append(line) }
        }
        while kept.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { kept.removeLast() }
        return kept
    }

    // MARK: Reading

    private static func read(_ lines: [String]) throws -> [String: FrontValue] {
        var values: [String: FrontValue] = [:]
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            // A key starts at the margin; an indented line here belongs to nothing.
            guard let lead = line.first, !lead.isWhitespace, let colon = line.firstIndex(of: ":") else {
                throw DuskError.nodeFrontMatter
            }
            let key = String(line[..<colon])
            let rest = line[line.index(after: colon)...]
            guard isKey(key), rest.isEmpty || rest.first?.isWhitespace == true, values[key] == nil,
                  values.count < maxKeys else { throw DuskError.nodeFrontMatter }
            var nested: [String] = []
            while index < lines.count, lines[index].isEmpty || lines[index].first?.isWhitespace == true {
                nested.append(lines[index])
                index += 1
            }
            values[key] = try value(rest.trimmingCharacters(in: .whitespaces), nested: nested)
        }
        return values
    }

    private static func value(_ head: String, nested: [String]) throws -> FrontValue {
        let more = nested.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if [">", "|", ">-", "|-", ">+", "|+"].contains(head) {
            return .text(block(nested, folded: head.hasPrefix(">")))
        }
        if head.isEmpty || head.hasPrefix("#") {
            if more.isEmpty { return .text("") }
            guard more.allSatisfy({ $0 == "-" || $0.hasPrefix("- ") }) else { return .other }
            guard more.count <= maxItems else { throw DuskError.nodeFrontMatter }
            return .list(try more.map { try scalar(String($0.dropFirst()).trimmingCharacters(in: .whitespaces)) })
        }
        let whole = ([head] + more).joined(separator: " ")
        if head.hasPrefix("[") { return try flowList(whole) }
        if head.hasPrefix("{") { return .other }
        return .text(try scalar(whole))
    }

    /// A plain, double- or single-quoted scalar; a plain one ends at ` #`.
    static func scalar(_ raw: String) throws -> String {
        guard let first = raw.first else { return "" }
        if first == "\"" || first == "'" {
            let (text, end) = try quoted(Array(raw), from: 0)
            let tail = String(raw.dropFirst(end)).trimmingCharacters(in: .whitespaces)
            guard tail.isEmpty || tail.hasPrefix("#") else { throw DuskError.nodeFrontMatter }
            return text
        }
        let plain = raw.range(of: " #").map { String(raw[..<$0.lowerBound]) } ?? raw
        return plain.trimmingCharacters(in: .whitespaces)
    }

    /// The quoted text starting at `start` and the index after its closing quote.
    private static func quoted(_ characters: [Character], from start: Int) throws -> (String, Int) {
        let quote = characters[start]
        var text = ""
        var index = start + 1
        while index < characters.count {
            let character = characters[index]
            if quote == "'" && character == "'" {
                if index + 1 < characters.count, characters[index + 1] == "'" {
                    text.append("'")
                    index += 2
                    continue
                }
                return (text, index + 1)
            }
            if quote == "\"" && character == "\\", index + 1 < characters.count {
                let escaped = characters[index + 1]
                switch escaped {
                case "n": text.append("\n")
                case "t": text.append("\t")
                case "\"", "\\", "/": text.append(escaped)
                default: text.append(contentsOf: ["\\", escaped])
                }
                index += 2
                continue
            }
            if quote == "\"" && character == "\"" { return (text, index + 1) }
            text.append(character)
            index += 1
        }
        throw DuskError.nodeFrontMatter
    }

    /// `[a, "b c", 'd']`: items split at commas outside quotes.
    private static func flowList(_ raw: String) throws -> FrontValue {
        let characters = Array(raw)
        var items: [String] = []
        var plain = ""
        var quotedItem: String?
        var index = 1
        while index < characters.count {
            let character = characters[index]
            switch character {
            case "\"", "'":
                guard plain.isBlank, quotedItem == nil else { throw DuskError.nodeFrontMatter }
                let (text, end) = try quoted(characters, from: index)
                quotedItem = text
                index = end
                continue
            case ",", "]":
                let item = quotedItem ?? plain.trimmingCharacters(in: .whitespaces)
                if quotedItem != nil || !item.isEmpty { items.append(item) }
                (plain, quotedItem) = ("", nil)
                guard items.count <= maxItems else { throw DuskError.nodeFrontMatter }
                if character == "]" {
                    let tail = String(characters[(index + 1)...]).trimmingCharacters(in: .whitespaces)
                    guard tail.isEmpty || tail.hasPrefix("#") else { throw DuskError.nodeFrontMatter }
                    return .list(items)
                }
            case "[", "{":
                return .other
            default:
                if quotedItem != nil {
                    guard character.isWhitespace else { throw DuskError.nodeFrontMatter }
                } else {
                    plain.append(character)
                }
            }
            index += 1
        }
        throw DuskError.nodeFrontMatter
    }

    /// The lines of `>` or `|` text without their common indent: `|` keeps the lines,
    /// `>` joins them with spaces and keeps blank lines as paragraph breaks.
    private static func block(_ lines: [String], folded: Bool) -> String {
        let indent = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0.isWhitespace }.count }.min() ?? 0
        let body = lines.map { String($0.dropFirst(min(indent, $0.prefix { $0.isWhitespace }.count))) }
        guard folded else { return body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        return body.split(whereSeparator: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            .map { $0.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 64 && key.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" || $0 == "-"
        }
    }
}
