// A fetched body as text the model can read: decoded by its charset, HTML turned into
// Markdown, and long text split into stable pages.
import Foundation

public enum WebText {
    /// Characters per page of `web_fetch`.
    public static let pageSize = 12_000

    /// The body as a string: the charset from the header, else a `<meta charset>` near the
    /// start of HTML, else UTF-8 (invalid bytes replaced).
    public static func decode(_ body: Data, charset: String?, html: Bool) -> String {
        let name = charset ?? (html ? metaCharset(body) : nil)
        if let name, let encoding = encoding(name), encoding != .utf8, let text = String(data: body, encoding: encoding) {
            return text
        }
        return String(decoding: body, as: UTF8.self)
    }

    /// Markdown for HTML, the text itself otherwise, and the page title when there is one.
    public static func document(_ response: WebResponse) -> HTMLDocument {
        let html = response.mediaType == "text/html" || response.mediaType == "application/xhtml+xml"
        let text = decode(response.body, charset: response.charset, html: html)
        return html ? HTMLText.markdown(text, base: response.url) : HTMLDocument(title: nil, markdown: text)
    }

    /// Page `number` (from 1) of `text` and the page count. Pages end at a paragraph or line
    /// break in their last fifth when there is one, so the same text always splits the same.
    public static func page(_ text: String, number: Int, size: Int = pageSize) -> (text: String, count: Int) {
        var pages: [Substring] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            guard rest.count > size else {
                pages.append(rest)
                break
            }
            let hard = rest.index(rest.startIndex, offsetBy: size)
            let soft = rest.index(rest.startIndex, offsetBy: size * 4 / 5)
            let window = rest[soft..<hard]
            let cut = window.range(of: "\n\n", options: .backwards)?.upperBound
                ?? window.lastIndex(of: "\n").map { rest.index(after: $0) } ?? hard
            pages.append(rest[..<cut])
            rest = rest[cut...]
        }
        guard !pages.isEmpty else { return ("", 1) }
        let index = min(max(number, 1), pages.count) - 1
        return (String(pages[index]), pages.count)
    }

    private static func encoding(_ name: String) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(name.prefix(40) as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    /// `<meta charset="…">` or the charset in a `<meta http-equiv>` content, in the first 2 KiB.
    private static func metaCharset(_ body: Data) -> String? {
        let head = String(decoding: body.prefix(2048), as: UTF8.self).lowercased()
        guard let range = head.range(of: "charset=") else { return nil }
        let value = head[range.upperBound...].drop { $0 == "\"" || $0 == "'" || $0 == " " }
        let name = value.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return name.isEmpty ? nil : String(name)
    }
}
