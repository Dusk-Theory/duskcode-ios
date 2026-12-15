// The Markdown side of `HTMLText`: tags open and close blocks and inline wrappers, text
// lands in the innermost one. Unclosed and misnested tags are closed by whatever comes
// next, so any input gives readable text.
import Foundation

struct MarkdownWriter {
    private enum Wrap {
        case link(String?)
        case strong, emphasis, code, strike
        case heading(Int)
    }

    private struct Capture {
        var wrap: Wrap
        var tag: String
        var text = ""
    }

    private struct Table {
        var rows = 0
        var cells = 0
    }

    let base: URL?
    let limit: Int
    private(set) var full = false
    private var output = ""
    private var size = 0
    /// Line breaks owed before the next line: 1 ends the line, 2 leaves a blank one.
    private var pending = 0
    private var line = ""
    private var captures: [Capture] = []
    private var lists: [(ordered: Bool, next: Int)] = []
    private var marker: String?
    private var quote = 0
    /// The quote depth of the last line written.
    private var lastQuote = 0
    private var pre = 0
    private var hidden: [String] = []
    private var tables: [Table] = []

    init(base: URL?, limit: Int) {
        self.base = base
        self.limit = limit
    }

    static func collapse(_ text: String) -> String {
        var result = ""
        var space = false
        for character in text {
            if character.isWhitespace && character != "\u{00A0}" {
                space = true
            } else {
                if space { result.append(" ") }
                space = false
                result.append(character)
            }
        }
        if space { result.append(" ") }
        return result
    }

    // MARK: Input

    mutating func text(_ text: String) {
        guard hidden.isEmpty, !full else { return }
        if pre > 0 {
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            for (index, piece) in lines.enumerated() {
                if index > 0 { emit(line); line = "" }
                line += piece
            }
            return
        }
        var piece = Self.collapse(text)
        if piece.hasPrefix(" "), target.isEmpty || target.hasSuffix(" ") { piece.removeFirst() }
        append(piece)
    }

    mutating func open(_ name: String, _ attributes: [String: String], selfClosing: Bool) {
        if !hidden.isEmpty || HTMLText.chrome.contains(name) {
            if !selfClosing, HTMLText.chrome.contains(name) { hidden.append(name) }
            return
        }
        switch name {
        case "br":
            if pre > 0 { emit(line); line = "" } else if captures.isEmpty && tables.isEmpty { flush() } else { append(" ") }
        case "hr":
            block(2); emit("---"); block(2)
        case "p": block(2)
        case "div", "section", "article", "main", "header", "figure", "figcaption", "address", "details", "summary",
             "dl", "dt", "dd", "center":
            block(1)
        case "h1", "h2", "h3", "h4", "h5", "h6":
            block(2)
            wrap(.heading(Int(name.dropFirst()) ?? 1), name)
        case "ul", "ol":
            block(1)
            lists.append((name == "ol", Int(attributes["start"] ?? "") ?? 1))
        case "li":
            block(1)
            if let last = lists.indices.last {
                marker = lists[last].ordered ? "\(lists[last].next). " : "- "
                if lists[last].ordered { lists[last].next += 1 }
            } else {
                marker = "- "
            }
        case "blockquote":
            block(2); quote += 1
        case "pre":
            block(2); emit("```"); pre += 1
        case "code" where pre == 0: wrap(.code, name)
        case "a": wrap(.link(link(attributes["href"], https: false)), name)
        case "strong", "b": wrap(.strong, name)
        case "em", "i": wrap(.emphasis, name)
        case "s", "del", "strike": wrap(.strike, name)
        case "img":
            if let source = link(attributes["src"], https: true) {
                let alt = Self.collapse(attributes["alt"] ?? "").filter { $0 != "[" && $0 != "]" }.prefix(200)
                if !target.isEmpty, !target.hasSuffix(" ") { append(" ") }
                append("![\(alt)](\(source))")
            }
        case "table":
            block(2); tables.append(Table())
        case "tr" where !tables.isEmpty:
            flush(); tables[tables.count - 1].cells = 0; append("|")
        case "td", "th":
            if !tables.isEmpty { tables[tables.count - 1].cells += 1 }
            append(" ")
        default:
            break
        }
    }

    mutating func close(_ name: String) {
        if !hidden.isEmpty {
            if let index = hidden.lastIndex(of: name) { hidden.removeSubrange(index...) }
            return
        }
        switch name {
        case "p": block(2)
        case "div", "section", "article", "main", "header", "figure", "figcaption", "address", "details", "summary",
             "dl", "dt", "dd", "center", "li":
            block(1)
        case "h1", "h2", "h3", "h4", "h5", "h6", "a", "code", "strong", "b", "em", "i", "s", "del", "strike":
            pop(name)
        case "ul", "ol":
            if !lists.isEmpty { lists.removeLast() }
            block(lists.isEmpty ? 2 : 1)
        case "blockquote":
            block(2); quote = max(0, quote - 1)
        case "pre" where pre > 0:
            if !line.isEmpty { emit(line) }
            line = ""
            pre -= 1
            emit("```")
            block(2)
        case "td", "th":
            append(" |")
        case "tr" where !tables.isEmpty:
            flush()
            let table = tables[tables.count - 1]
            if table.rows == 0, table.cells > 0 {
                emit("|" + String(repeating: " --- |", count: table.cells))
            }
            tables[tables.count - 1].rows += 1
        case "table" where !tables.isEmpty:
            tables.removeLast(); block(2)
        default:
            break
        }
    }

    mutating func finish() -> String {
        while !captures.isEmpty { pop(captures[captures.count - 1].tag) }
        if pre > 0 {
            if !line.isEmpty { emit(line) }
            line = ""
            emit("```")
        }
        flush()
        if full { output += "\n\n[The page was cut here: too long.]" }
        return output
    }

    // MARK: Output

    /// Where inline text goes now: the innermost wrapper, or the line.
    private var target: String { captures.last?.text ?? line }

    private mutating func append(_ text: String) {
        guard !text.isEmpty else { return }
        if captures.isEmpty { line += text } else { captures[captures.count - 1].text += text }
        if size + line.count > limit { full = true }
    }

    /// Open an inline wrapper. One inside another of the same tag, or past a small depth,
    /// adds nothing but cost, so it is ignored: closing never copies text more than a few
    /// times however deep the input nests.
    private mutating func wrap(_ wrap: Wrap, _ tag: String) {
        guard captures.count < 8, !captures.contains(where: { $0.tag == tag }) else { return }
        captures.append(Capture(wrap: wrap, tag: tag))
    }

    /// Close the wrapper opened by `tag` and every wrapper inside it.
    private mutating func pop(_ tag: String) {
        guard let index = captures.lastIndex(where: { $0.tag == tag }) else { return }
        while captures.count > index {
            let capture = captures.removeLast()
            let inner = capture.text.trimmingCharacters(in: .whitespaces)
            let formatted: String
            switch capture.wrap {
            case let .heading(level):
                flush()
                if !inner.isEmpty { emit(String(repeating: "#", count: min(level, 6)) + " " + inner) }
                block(2)
                continue
            case let .link(href): formatted = href.map { inner.isEmpty ? "" : "[\(inner)](\($0))" } ?? inner
            case .strong: formatted = inner.isEmpty ? "" : "**\(inner)**"
            case .emphasis: formatted = inner.isEmpty ? "" : "_\(inner)_"
            case .code: formatted = inner.isEmpty ? "" : "`\(inner)`"
            case .strike: formatted = inner.isEmpty ? "" : "~~\(inner)~~"
            }
            let lead = capture.text.hasPrefix(" ") && !target.isEmpty && !target.hasSuffix(" ") ? " " : ""
            let trail = capture.text.hasSuffix(" ") && !inner.isEmpty ? " " : ""
            append(lead + formatted + trail)
        }
    }

    /// End the current block; inside a wrapper or a table cell a block is only a space.
    private mutating func block(_ breaks: Int) {
        if !captures.isEmpty || !tables.isEmpty {
            if !target.isEmpty, !target.hasSuffix(" ") { append(" ") }
            return
        }
        flush()
        if !output.isEmpty { pending = max(pending, breaks) }
    }

    private mutating func flush() {
        let text = line.trimmingCharacters(in: .whitespaces)
        line = ""
        if !text.isEmpty { emit(text) }
    }

    /// Write one line with its quote and list prefix.
    private mutating func emit(_ text: String) {
        guard !full else { return }
        var prefix = String(repeating: "> ", count: quote)
        if !lists.isEmpty {
            prefix += String(repeating: "  ", count: lists.count - 1) + (marker ?? "  ")
            marker = nil
        }
        if !output.isEmpty { output += pending >= 2 ? (min(quote, lastQuote) > 0 ? "\n>\n" : "\n\n") : "\n" }
        lastQuote = quote
        pending = 1
        let lineText = prefix + text
        output += lineText
        size += lineText.count + 2
        if size > limit { full = true }
    }

    /// An absolute http(s) URL (https only for images), without credentials; nil otherwise.
    private func link(_ raw: String?, https: Bool) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw.utf8.count <= 2048,
              let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), https ? scheme == "https" : scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        let text = url.absoluteString
        guard !text.contains(")"), !text.contains(" ") else { return text.replacingOccurrences(of: ")", with: "%29")
            .replacingOccurrences(of: " ", with: "%20") }
        return text
    }
}
