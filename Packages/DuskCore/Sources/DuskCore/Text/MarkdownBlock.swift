import Foundation

public struct MarkdownRun: Codable, Sendable, Equatable {
    public var text: String
    public var bold: Bool
    public var italic: Bool
    public var strike: Bool
    public var code: Bool
    public var link: String?
    /// A colour label (`Marks`): `text` is the label's words, drawn plain in the tone.
    public var tone: MarkTone?

    public init(text: String, bold: Bool = false, italic: Bool = false, strike: Bool = false,
                code: Bool = false, link: String? = nil, tone: MarkTone? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.strike = strike
        self.code = code
        self.link = link
        self.tone = tone
    }
}

/// One display block. `kind` values and the use of each field are defined by
/// native/src/markdown.rs (text, heading, code, list item, rule, table…).
public struct MarkdownBlock: Codable, Sendable, Equatable {
    public var kind: String
    public var runs: [MarkdownRun]
    public var marker: String
    public var indent: Int
    public var quote: Bool
    public var level: Int
    public var language: String
    public var rows: [[[MarkdownRun]]]
    /// How many block quotes hold this block, 0...6; `quote` is `quoteDepth > 0`.
    public var quoteDepth: Int
    /// Per table column: "left", "center", "right" or "" (unset).
    public var alignments: [String]

    public init(kind: String, runs: [MarkdownRun] = [], marker: String = "", indent: Int = 0,
                quote: Bool = false, level: Int = 0, language: String = "", rows: [[[MarkdownRun]]] = [],
                quoteDepth: Int? = nil, alignments: [String] = []) {
        self.quoteDepth = quoteDepth ?? (quote ? 1 : 0)
        self.alignments = alignments
        self.kind = kind
        self.runs = runs
        self.marker = marker
        self.indent = indent
        self.quote = quote
        self.level = level
        self.language = language
        self.rows = rows
    }
}

extension MarkdownBlock {
    private enum CodingKeys: String, CodingKey {
        case kind, runs, marker, indent, quote, level, language, rows, quoteDepth, alignments
    }

    /// The fields added after Android's format may be missing.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let quote = try c.decode(Bool.self, forKey: .quote)
        self.init(kind: try c.decode(String.self, forKey: .kind), runs: try c.decode([MarkdownRun].self, forKey: .runs),
                  marker: try c.decode(String.self, forKey: .marker), indent: try c.decode(Int.self, forKey: .indent),
                  quote: quote, level: try c.decode(Int.self, forKey: .level),
                  language: try c.decode(String.self, forKey: .language),
                  rows: try c.decode([[[MarkdownRun]]].self, forKey: .rows),
                  quoteDepth: try c.decodeIfPresent(Int.self, forKey: .quoteDepth),
                  alignments: try c.decodeIfPresent([String].self, forKey: .alignments) ?? [])
    }
}
