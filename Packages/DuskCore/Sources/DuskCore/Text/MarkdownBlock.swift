import Foundation

public struct MarkdownRun: Codable, Sendable, Equatable {
    public var text: String
    public var bold: Bool
    public var italic: Bool
    public var strike: Bool
    public var code: Bool
    public var link: String?

    public init(text: String, bold: Bool = false, italic: Bool = false, strike: Bool = false,
                code: Bool = false, link: String? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.strike = strike
        self.code = code
        self.link = link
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

    public init(kind: String, runs: [MarkdownRun] = [], marker: String = "", indent: Int = 0,
                quote: Bool = false, level: Int = 0, language: String = "", rows: [[[MarkdownRun]]] = []) {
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
