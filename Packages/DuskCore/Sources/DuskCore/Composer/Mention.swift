// `@name` words in the composer: the word being typed before the cursor and the names it may
// go on to.
import Foundation

public enum Mention {
    /// Most names offered at once.
    public static let maxMatches = 8

    /// The `@` word that ends at `cursor` (a UTF-16 offset in `text`): its range (with the
    /// `@`) and what follows the `@`. Nil when the cursor is not right after such a word. The
    /// `@` must start the text or follow whitespace, so mail addresses are not mentions.
    public static func word(in text: String, cursor: Int) -> (range: Range<String.Index>, typed: String)? {
        let utf16 = text.utf16
        guard cursor >= 0, cursor <= utf16.count,
              let end = utf16.index(utf16.startIndex, offsetBy: cursor, limitedBy: utf16.endIndex)?
                .samePosition(in: text) else { return nil }
        var start = end
        var length = 0
        while start > text.startIndex {
            let previous = text.index(before: start)
            let c = text[previous]
            if c == "@" {
                let atStart = previous == text.startIndex || text[text.index(before: previous)].isWhitespace
                guard atStart else { return nil }
                return (previous..<end, String(text[start..<end]))
            }
            guard isNameCharacter(c), length < 64 else { return nil }
            length += 1
            start = previous
        }
        return nil
    }

    /// Names that start with `typed` (case-insensitive), not equal to it, at most `maxMatches`.
    public static func matches(_ typed: String, names: [String]) -> [String] {
        let lower = typed.lowercased()
        var seen = Set<String>()
        return names.filter { name in
            let key = name.lowercased()
            return key.hasPrefix(lower) && key != lower && seen.insert(key).inserted
        }
        .prefix(maxMatches)
        .map { $0 }
    }

    /// `text` with the mention word at `range` replaced by `@name ` and the cursor after it
    /// (as a UTF-16 offset).
    public static func complete(_ text: String, range: Range<String.Index>, name: String) -> (text: String, cursor: Int) {
        var result = text
        let insert = "@" + name + " "
        result.replaceSubrange(range, with: insert)
        let cursor = text[..<range.lowerBound].utf16.count + insert.utf16.count
        return (result, cursor)
    }

    /// Letters, digits, marks, `-`, `_` and `.`: what a name is made of.
    public static func isNameCharacter(_ c: Character) -> Bool {
        c == "-" || c == "_" || c == "." || c.isLetter || c.isNumber
            || c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .nonspacingMark }
    }
}
