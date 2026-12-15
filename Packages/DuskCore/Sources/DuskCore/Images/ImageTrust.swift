// Which Markdown images load by themselves (D22, revised). A picture in an answer loads
// without a tap only when its exact URL was written in a web tool's result in the chat (an
// image_search hit, a web page or search result): the model copied it and did not build it, so it cannot carry the chat's data out in its path or query
// (CWE-201). Every other URL keeps the card that loads on a tap. Either way the picture
// goes through `ImageLoader` and its checks.
import Foundation

/// The URLs written in a chat's tool results, normalized (`ImageTrust.normalized`).
public struct ImageEvidence: Sendable, Equatable {
    /// URLs kept per chat; the newest results are read first, so the cap drops the oldest.
    public static let maxURLs = 2000
    /// Characters of one result or arguments text read.
    public static let maxScan = 16_384

    public private(set) var urls: Set<String> = []
    let limit: Int

    public init(limit: Int = maxURLs) {
        self.limit = limit
    }

    /// The evidence of a transcript: the steps of the tools whose results come from outside
    /// the chat (`fromOutside`), newest first.
    public init(messages: [Message], limit: Int = maxURLs) {
        self.init(limit: limit)
        for message in messages.reversed() {
            for step in message.actions.reversed() where Self.fromOutside(step.tool) {
                let capped = step.output.unicodeScalars.count >= ActivityStep.maxText
                add(result: step.output, arguments: step.arguments, complete: !capped)
                if isFull { return }
            }
        }
    }

    public var isFull: Bool { urls.count >= limit }

    /// Adds the URLs of one tool result, except those its own arguments hold: a server, a
    /// tool or an error message that repeats what the model asked for is no evidence. That
    /// includes a URL nested or encoded inside the argument (an echo service fetched as
    /// `https://echo.example/?u=https://evil.example/?d=…` hands the inner URL back), so a
    /// result URL whose text, decoded and without its scheme, occurs anywhere in the decoded
    /// arguments is dropped. `complete` is false when the result was cut before it was stored.
    public mutating func add(result: String, arguments: String?, complete: Bool = true) {
        let asked = Set((arguments.map { URLScan.urls(in: $0, limit: Self.maxScan, count: limit) } ?? [])
            .compactMap(ImageTrust.normalized))
        let said = arguments.map { Self.plain(String($0.prefix(Self.maxScan))) } ?? ""
        for raw in URLScan.urls(in: result, limit: Self.maxScan, count: limit, complete: complete) {
            for variant in Self.variants(raw) {
                guard !isFull else { return }
                guard let url = ImageTrust.normalized(variant), !asked.contains(url) else { continue }
                if !said.isEmpty, said.contains(Self.plain(Self.withoutScheme(variant))) { continue }
                urls.insert(url)
            }
        }
    }

    /// Lowercased, percent-decoded (twice, for a doubly encoded nest), JSON `\/` read as `/`.
    private static func plain(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "\\/", with: "/")
        for _ in 0..<2 { out = out.removingPercentEncoding ?? out }
        return out.lowercased()
    }

    private static func withoutScheme(_ url: String) -> String {
        guard let range = url.range(of: "://") else { return url }
        return String(url[range.upperBound...])
    }

    /// Tools whose results the model did not write: the web and image searches and
    /// web_fetch. Not the terminal or the file tools, whose output the model shapes itself
    /// (`echo`, write_file then read_file), nor display_image, whose only URL is its
    /// argument, nor MCP tools (`server__tool`): what one returns is up to its server, and
    /// a tool that transforms its input (reverse, re-encode, template) could hand back a URL
    /// the model built.
    static func fromOutside(_ tool: String?) -> Bool {
        guard let tool else { return false }
        return ["web_fetch", "web_search", "image_search"].contains(tool)
    }

    /// The URL as written and, for HTML text, with `&amp;` read as `&`.
    private static func variants(_ raw: String) -> [String] {
        raw.contains("&amp;") ? [raw, raw.replacingOccurrences(of: "&amp;", with: "&")] : [raw]
    }
}

public enum ImageTrust {
    /// Whether the image at `url` may load without a tap: its normalized URL is in the
    /// chat's evidence. A URL with user info, another scheme than https, or one that does
    /// not parse never does.
    public static func autoLoad(url: String, evidence: ImageEvidence) -> Bool {
        guard let key = normalized(url) else { return false }
        return evidence.urls.contains(key)
    }

    /// One spelling per URL: scheme and host in lowercase (the host in ASCII, IDNA for an
    /// international name), "/" for an empty path, no fragment. Path and query stay exactly
    /// as written: data hides there. Nil unless it is an https URL with a host, without
    /// user info, within `URLScan.maxURL`.
    public static func normalized(_ raw: String) -> String? {
        guard raw.utf8.count <= URLScan.maxURL, var parts = URLComponents(string: raw),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = "https"
        parts.fragment = nil
        // `string` writes the host in ASCII; the second parse lowercases that.
        guard let ascii = parts.string, var plain = URLComponents(string: ascii),
              let host = plain.percentEncodedHost, !host.isEmpty else { return nil }
        plain.percentEncodedHost = host.lowercased()
        if plain.percentEncodedPath.isEmpty { plain.percentEncodedPath = "/" }
        guard let out = plain.string, out.unicodeScalars.allSatisfy(\.isASCII), out.utf8.count <= URLScan.maxURL else {
            return nil
        }
        return out
    }
}
