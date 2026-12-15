// image_search: freely licensed pictures from Wikimedia Commons, each with its licence and
// author, so the answer can credit them. Nothing is downloaded here: the model shows a
// picture with a lone `![…](url)` line, which loads by itself because its URL is in this
// result (`ImageTrust`, D22), or with display_image.
import Foundation

public struct ImageSearchTool: ConnectorTool {
    static let endpoint = "https://commons.wikimedia.org/w/api.php"

    let client: WebClient

    public init(client: WebClient = WebClient()) {
        self.client = client
    }

    public var name: String { "image_search" }

    public var description: String {
        "Find freely licensed images on Wikimedia Commons. Returns image links with their licence and author. "
            + "To show one, put ![short description](image link) alone on its own line in your answer and credit "
            + "the author and licence under it; or call display_image to keep it in the chat."
    }

    public var schema: String {
        """
        {"type":"object","properties":{\
        "query":{"type":"string","description":"What the image should show."},\
        "count":{"type":"integer","minimum":1,"maximum":10,"description":"How many images, 5 by default."}},\
        "required":["query"],"additionalProperties":false}
        """
    }

    public func run(_ arguments: String) async throws -> String {
        let arguments = try ConnectorArguments(arguments, allowed: ["query", "count"])
        let query = try arguments.string("query", max: 300, required: true) ?? ""
        let count = try arguments.integer("count", in: 1...10) ?? 5
        let images = try await search(query, count: count)
        guard !images.isEmpty else { return "Wikimedia Commons has no images for this query." }
        let list = images.enumerated().map { index, image in
            """
            \(index + 1). \(image.title) — \(image.width)×\(image.height)
               Image: \(image.url)
               Page: \(image.page)
               Licence: \(image.licence)\(image.author.map { " · Author: \($0)" } ?? "")
            """
        }.joined(separator: "\n")
        return Untrusted.wrap("Images from Wikimedia Commons:\n\n" + list, source: "commons.wikimedia.org")
    }

    struct Found: Equatable {
        var title: String
        /// A thumbnail at most 1024 px wide, on upload.wikimedia.org.
        var url: String
        var page: String
        var width: Int
        var height: Int
        var licence: String
        var author: String?
    }

    func search(_ query: String, count: Int) async throws -> [Found] {
        var parts = URLComponents(string: Self.endpoint)!
        parts.queryItems = [
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("generator", "search"),
            ("gsrsearch", query + " filetype:bitmap"), ("gsrnamespace", "6"), ("gsrlimit", String(count)),
            ("prop", "imageinfo"), ("iiprop", "url|size|extmetadata"), ("iiurlwidth", "1024"),
            ("iiextmetadatafilter", "LicenseShortName|Artist|UsageTerms"),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = parts.url else { throw WebError.invalidURL }
        let response = try await client.get(url, policy: .api)
        return Self.parse(try SearchBackends.object(response.body))
    }

    /// The images of an API answer (formatversion 2), in search order.
    static func parse(_ json: [String: Any]) -> [Found] {
        let pages = (json["query"] as? [String: Any])?["pages"] as? [[String: Any]] ?? []
        return pages
            .sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
            .compactMap { page in
                guard let info = (page["imageinfo"] as? [[String: Any]])?.first,
                      let url = (info["thumburl"] as? String ?? info["url"] as? String).flatMap(SearchBackends.clean),
                      url.hasPrefix("https://upload.wikimedia.org/"),
                      let link = (info["descriptionurl"] as? String).flatMap(SearchBackends.clean) else { return nil }
                let meta = info["extmetadata"] as? [String: Any] ?? [:]
                func field(_ name: String) -> String? {
                    let raw = (meta[name] as? [String: Any])?["value"] as? String ?? ""
                    let text = SearchBackends.line(HTMLText.markdown(raw, base: nil).markdown, max: 200)
                        .replacingOccurrences(of: "**", with: "")
                    return text.isEmpty ? nil : text
                }
                let title = (page["title"] as? String ?? "").replacingOccurrences(of: "File:", with: "")
                return Found(title: SearchBackends.line(title, max: 200), url: url, page: link,
                             width: info["thumbwidth"] as? Int ?? info["width"] as? Int ?? 0,
                             height: info["thumbheight"] as? Int ?? info["height"] as? Int ?? 0,
                             licence: field("LicenseShortName") ?? field("UsageTerms") ?? "see the page",
                             author: field("Artist").map(Self.plainAuthor))
            }
    }

    /// An author as plain words: Markdown links reduced to their text.
    private static func plainAuthor(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\[([^\]]*)\]\([^)]*\)"#) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
    }
}
