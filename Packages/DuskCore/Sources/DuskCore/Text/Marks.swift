// Coloured labels inside a message's text, written `{{tone: label}}`: a port of the
// original's protocol/src/thread/transcript/mark.rs. The tone is one of a fixed set the app
// maps to its theme; the model never names a colour.
import Foundation

/// What a label says about its text. The app gives each a colour of its theme.
public enum MarkTone: String, Codable, Sendable, CaseIterable {
    case neutral, info, success, warning, danger, accent
}

/// A piece of a message's text: as written, or a label.
public enum MarkSpan: Equatable, Sendable {
    case text(Substring)
    /// `text` is plain: drawn as it is, never as Markdown or a link.
    case mark(tone: MarkTone, text: Substring)
}

public enum Marks {
    /// How long a label may be, in characters; a longer one stays the text it was written as.
    public static let maxLabel = 40

    /// The sentence the system prompt carries while `Settings.labels` is on.
    public static let promptNote = "\n\nIn your own text, `{{success: Passed}}` draws a coloured label; the tones are neutral, info, success, warning, danger and accent. Use labels sparingly, for short statuses."

    /// Splits text into what is written and the labels in it. Anything that is not exactly a
    /// label stays text, so nothing is lost. Called on the prose runs the Markdown parser
    /// gives, never on code; a label has no Markdown characters, so a run holds it whole.
    /// Linear: each `{{` looks at most `maxLabel` characters ahead.
    public static func spans(_ text: String) -> [MarkSpan] {
        var spans: [MarkSpan] = []
        var written = text.startIndex
        var at = text.startIndex
        while let open = text[at...].range(of: "{{")?.lowerBound {
            guard let (tone, label, end) = mark(in: text, at: open) else {
                at = text.index(after: open)
                continue
            }
            if written < open { spans.append(.text(text[written..<open])) }
            spans.append(.mark(tone: tone, text: label))
            at = end
            written = end
        }
        if written < text.endIndex { spans.append(.text(text[written...])) }
        return spans
    }

    /// The text with each label replaced by its words, for copying and wherever labels are
    /// not drawn.
    public static func unmarked(_ text: String) -> String {
        guard text.contains("{{") else { return text }
        return spans(text).map { span in
            switch span {
            case let .text(text), let .mark(_, text): String(text)
            }
        }.joined()
    }

    /// The label starting at `open`: its tone, its words and the index after its `}}`.
    private static func mark(in text: String, at open: String.Index) -> (MarkTone, Substring, String.Index)? {
        var rest = text[open...].dropFirst(2)
        guard let tone = MarkTone.allCases.first(where: { rest.hasPrefix($0.rawValue + ":") }) else { return nil }
        rest = rest.dropFirst(tone.rawValue.count + 1)
        if rest.first == " " { rest = rest.dropFirst() }
        var count = 0
        var index = rest.startIndex
        while index < rest.endIndex {
            let c = rest[index]
            if c == "}" {
                guard rest[index...].hasPrefix("}}") else { return nil }
                let label = rest[rest.startIndex..<index]
                guard !label.isEmpty, label.first != " ", label.last != " " else { return nil }
                return (tone, label, rest.index(index, offsetBy: 2))
            }
            if count == maxLabel || !allowed(c) { return nil }
            count += 1
            index = rest.index(after: index)
        }
        return nil
    }

    /// Plain, and not a character Markdown gives a meaning: a label cannot open a link, a
    /// tag, emphasis or code, and cannot hold another label.
    private static func allowed(_ c: Character) -> Bool {
        if "{}`*_[]<>\\".contains(c) { return false }
        return c.unicodeScalars.allSatisfy { scalar in
            (!scalar.properties.generalCategory.isControlOrFormat || joins(scalar)) && !hidden(scalar)
        }
    }

    /// The joiners real text needs (Indic and Persian shaping, emoji sequences).
    private static func joins(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x200C || scalar.value == 0x200D || scalar.value == 0x00AD
    }

    /// Scalars that draw nothing or reorder what is shown, beyond the format category.
    private static func hidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x034F, 0x115F...0x1160, 0x17B4...0x17B5, 0x180B...0x180F, 0x3164, 0xFE00...0xFE0D,
             0xFFA0, 0xE0000...0xE0FFF, 0x2028...0x2029:
            true
        default:
            false
        }
    }
}

private extension Unicode.GeneralCategory {
    var isControlOrFormat: Bool {
        switch self {
        case .control, .format, .lineSeparator, .paragraphSeparator, .unassigned, .privateUse, .surrogate: true
        default: false
        }
    }
}
