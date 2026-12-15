// Answers into display blocks, on top of swift-markdown (cmark-gfm).
import Foundation
import Markdown

public struct DuskMarkdownParser: MarkdownParser {
    public init() {}

    public func parse(_ text: String) -> [MarkdownBlock] {
        if text.isEmpty { return [] }
        var doc = MarkdownDocumentBuilder()
        let root = Markdown.Document(parsing: text)
        // cmark always ends code with a newline; pulldown-cmark does not when the text stops
        // mid-block (streaming): an unfinished last line stays without it.
        let lastLine = text.split(separator: "\n", omittingEmptySubsequences: false).last.map {
            $0.trimmingCharacters(in: .whitespaces)
        } ?? ""
        let closing = lastLine.count >= 3 && (lastLine.allSatisfy { $0 == "`" } || lastLine.allSatisfy { $0 == "~" })
        let children = Array(root.children)
        for (i, child) in children.enumerated() {
            if i == children.count - 1, !text.hasSuffix("\n"), !closing,
               let code = child as? CodeBlock, code.code.hasSuffix("\n") {
                doc.walk(CodeBlock(language: code.language, String(code.code.dropLast())))
            } else {
                doc.walk(child)
            }
        }
        doc.finish()
        return doc.blocks
    }
}

/// The state machine of markdown.rs `Document`, fed by a walk over the cmark-gfm tree that
/// produces the same start/end/text order as pulldown-cmark events.
struct MarkdownDocumentBuilder {
    var blocks: [MarkdownBlock] = []
    var current = MarkdownBlock(kind: "")
    var lists: [UInt64?] = []
    var quotes = 0
    var bold = 0
    var italic = 0
    var strike = 0
    var link: String?

    mutating func finish() {
        var block = current
        current = MarkdownBlock(kind: "")
        if block.kind.isEmpty {
            if block.runs.isEmpty { return }
            block.kind = "text"
        }
        block.indent = min(max(lists.count - 1, 0), 6)
        block.quote = quotes > 0
        block.quoteDepth = min(quotes, 6)
        if block.kind != "code" {
            block.runs = Self.labelled(block.runs)
            block.rows = block.rows.map { $0.map(Self.labelled) }
        }
        blocks.append(block)
    }

    mutating func text(_ text: String, code: Bool = false) {
        if let last = current.runs.last,
           last.bold == (bold > 0), last.italic == (italic > 0), last.strike == (strike > 0),
           last.code == code, last.link == link {
            current.runs[current.runs.count - 1].text += text
            return
        }
        current.runs.append(MarkdownRun(text: text, bold: bold > 0, italic: italic > 0,
                                        strike: strike > 0, code: code, link: link))
    }

    /// Prose runs with their colour labels (`Marks`) split out. Code and links stay as written.
    static func labelled(_ runs: [MarkdownRun]) -> [MarkdownRun] {
        guard runs.contains(where: { !$0.code && $0.link == nil && $0.text.contains("{{") }) else { return runs }
        return runs.flatMap { run -> [MarkdownRun] in
            guard !run.code, run.link == nil, run.text.contains("{{") else { return [run] }
            return Marks.spans(run.text).map { span in
                var piece = run
                switch span {
                case let .text(text):
                    piece.text = String(text)
                case let .mark(tone, text):
                    piece.text = String(text)
                    piece.tone = tone
                }
                return piece
            }
        }
    }

    static func safeLink(_ dest: String?) -> String? {
        guard let dest, var parts = URLComponents(string: dest.trimmingCharacters(in: .whitespaces)),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = scheme
        if parts.path.isEmpty { parts.path = "/" }
        guard let out = parts.string, out.utf8.count <= 4096 else { return nil }
        return out
    }

    /// A paragraph that is one `![alt](https://…)` and nothing else becomes an "image" block:
    /// `runs[0]` holds the alt text and, as its link, the image URL. The app loads it by
    /// itself only when a tool result held that URL, else on a tap (`ImageTrust`, D22); an
    /// image inside text stays its alt text.
    static func loneImage(_ paragraph: Paragraph) -> MarkdownBlock? {
        let parts = paragraph.children.filter { child in
            !(child is SoftBreak || child is LineBreak || (child as? Markdown.Text)?.string.isBlank == true)
        }
        guard parts.count == 1, let image = parts.first as? Markdown.Image,
              let url = safeLink(image.source), url.hasPrefix("https://") else { return nil }
        let alt = String(image.plainText.prefix(300))
        return MarkdownBlock(kind: "image", runs: [MarkdownRun(text: alt, link: url)])
    }

    mutating func walk(_ node: Markup) {
        switch node {
        case let n as Strong:
            bold += 1; children(n); bold -= 1
        case let n as Emphasis:
            italic += 1; children(n); italic -= 1
        case let n as Strikethrough:
            strike += 1; children(n); strike -= 1
        case let n as Markdown.Link:
            link = Self.safeLink(n.destination); children(n); link = nil
        case let n as Markdown.Image:
            children(n)   // media is never fetched; the alt text stays
        case let n as Heading:
            current.level = n.level; children(n); finish()
        case let n as BlockQuote:
            finish(); quotes += 1; children(n); finish(); quotes -= 1
        case let n as UnorderedList:
            finish(); lists.append(nil); children(n); finish(); lists.removeLast()
        case let n as OrderedList:
            finish(); lists.append(UInt64(n.startIndex)); children(n); finish(); lists.removeLast()
        case let n as ListItem:
            finish()
            if let top = lists.last, let number = top {
                current.marker = "\(number)."
                lists[lists.count - 1] = number == UInt64.max ? number : number + 1
            } else {
                current.marker = "•"
            }
            if let box = n.checkbox { current.marker = box == .checked ? "☑" : "☐" }
            children(n)
            finish()
        case let n as CodeBlock:
            current.kind = "code"
            if let info = n.language {
                current.language = String(info.split(whereSeparator: { $0.isWhitespace }).first?.prefix(32) ?? "")
            }
            text(n.code)
            finish()
        case let n as HTMLBlock:
            text(n.rawHTML); finish()
        case let n as InlineHTML:
            text(n.rawHTML)
        case let n as Markdown.Table:
            current.kind = "table"
            current.alignments = n.columnAlignments.map { alignment in
                switch alignment {
                case .left: "left"
                case .center: "center"
                case .right: "right"
                case nil: ""
                }
            }
            walkTable(n)
            finish()
        case let n as Markdown.Text:
            text(n.string)
        case let n as InlineCode:
            text(n.code, code: true)
        case is SoftBreak, is LineBreak:
            text("\n")
        case is ThematicBreak:
            current.kind = "rule"; finish()
        case let n as Paragraph:
            if let image = Self.loneImage(n) {
                finish()
                current = image
                finish()
            } else {
                children(n); finish()
            }
        default:
            children(node)
        }
    }

    private mutating func children(_ node: Markup) {
        for child in node.children { walk(child) }
    }

    private mutating func walkTable(_ table: Markdown.Table) {
        func row(_ cells: some Sequence<Markdown.Table.Cell>, _ self_: inout MarkdownDocumentBuilder) {
            self_.current.rows.append([])
            for cell in cells {
                self_.children(cell)
                let runs = self_.current.runs
                self_.current.runs = []
                self_.current.rows[self_.current.rows.count - 1].append(runs)
            }
        }
        row(table.head.cells, &self)
        for r in table.body.rows { row(r.cells, &self) }
    }
}
