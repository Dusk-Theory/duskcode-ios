import Foundation

/// Display parsing of answers: CommonMark with tables, strikethrough and task lists. HTML is
/// shown as text and media is never fetched.
/// Block kinds: "text" (paragraphs, headings with `level` 1...6, list items with `marker`
/// "•", "3.", "☑" or "☐" and `indent` 0...6), "code" (`language` up to 32 characters, the
/// text in one run), "rule", "table" (`rows` of cells of runs). `quote` marks blocks inside
/// a block quote. Links keep only http and https targets without credentials, at most 4096
/// characters. Must be safe to call from any thread and on unfinished streaming text.
public protocol MarkdownParser: Sendable {
    func parse(_ text: String) -> [MarkdownBlock]
}
