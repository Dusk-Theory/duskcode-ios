// What "contains" means for search everywhere: across chats (the `dusk_contains` SQL
// function), inside a chat (the find bar) and for snippets. Case and diacritics are folded
// by Unicode rules without a locale, so "ЁЖ" finds "ёж" and "е", "Cafe" finds "café", and
// the answer never depends on the device's language. The query is text, never a pattern:
// `%`, `_`, `*` and quotes match themselves.
import Foundation

public enum TextFold {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// `text` holds `query`, folded. An empty query matches nothing.
    public static func contains(_ text: String, _ query: String) -> Bool {
        !query.isEmpty && text.range(of: query, options: options) != nil
    }

    /// Where `query` stands in `text`, in order, at most `limit` of them.
    public static func ranges(of query: String, in text: String, limit: Int = 1_000) -> [Range<String.Index>] {
        guard !query.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        var from = text.startIndex
        while found.count < limit, let range = text.range(of: query, options: options, range: from..<text.endIndex) {
            found.append(range)
            // An empty match cannot happen for a non-empty query; step past it anyway.
            from = range.upperBound > range.lowerBound ? range.upperBound : text.index(after: range.lowerBound)
            if from >= text.endIndex { break }
        }
        return found
    }

    /// One line around the first match: `before` characters ahead of it, `length` in all,
    /// line breaks and tabs as spaces, "…" where text was cut (the original's `snippet`).
    public static func snippet(_ text: String, query: String, before: Int = 40, length: Int = 160) -> String {
        let match = text.range(of: query, options: options)?.lowerBound ?? text.startIndex
        let start = text.index(match, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
        let line = String(text[start..<end].map { $0.isWhitespace ? " " : $0 })
        return (start > text.startIndex ? "\u{2026}" : "") + line + (end < text.endIndex ? "\u{2026}" : "")
    }

    /// Ids of the messages a reader can find in a chat: what the user and the model wrote
    /// (not tool steps), in order.
    public static func matches(_ query: String, in messages: [Message]) -> [Int64] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return messages.filter { ($0.role == "user" || $0.role == "assistant") && contains($0.content, query) }.map(\.id)
    }
}
