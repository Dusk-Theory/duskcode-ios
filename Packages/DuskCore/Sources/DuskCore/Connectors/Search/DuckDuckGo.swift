// DuckDuckGo's HTML results page, read like a browser would (experimental, D21): no key
// and no setup, but DuckDuckGo may answer automated searches with a CAPTCHA, which is
// reported plainly instead of as "no results".
import Foundation

struct DuckDuckGo: SearchBackend {
    static let endpoint = "https://html.duckduckgo.com/html/"

    let client: WebClient

    var label: String { "DuckDuckGo (experimental)" }

    func search(_ query: String, count: Int) async throws -> [WebHit] {
        var parts = URLComponents(string: Self.endpoint)!
        parts.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = parts.url else { throw WebError.invalidURL }
        let response: WebResponse
        do {
            response = try await client.get(url, policy: .pages)
        } catch let WebError.status(code) where code == 403 || code == 429 {
            throw Self.captcha
        }
        let page = WebText.decode(response.body, charset: response.charset, html: true)
        return try Self.results(page, count: count)
    }

    static let captcha = ConnectorError.refused(
        "DuckDuckGo asked for a CAPTCHA: it blocks automated searches from time to time. "
            + "Try again later, or the user can choose SearXNG or Brave in Settings › Connectors."
    )

    /// The organic results of a results page; ads and DuckDuckGo's own links are skipped.
    static func results(_ html: String, count: Int) throws -> [WebHit] {
        let lower = html.lowercased()
        if lower.contains("anomaly-modal") || lower.contains("challenge-form") || lower.contains("bots use duckduckgo") {
            throw captcha
        }
        let bytes = Array(html.utf8)
        var hits: [WebHit] = []
        var current: WebHit?
        /// The field being read and the tag that ends it.
        var reading: (field: WritableKeyPath<WebHit, String>, tag: String)?
        var i = 0
        while i < bytes.count, hits.count < count {
            guard bytes[i] == UInt8(ascii: "<"), let tag = Tag.parse(bytes, at: i) else {
                let end = bytes[i...].dropFirst().firstIndex(of: UInt8(ascii: "<")) ?? bytes.count
                if let field = reading?.field, current != nil, current![keyPath: field].utf8.count < 2000 {
                    current![keyPath: field] += String(decoding: bytes[i..<end], as: UTF8.self)
                }
                i = end
                continue
            }
            i = tag.end
            if tag.closing {
                if tag.name == reading?.tag { reading = nil }
                continue
            }
            let classes = (tag.attributes["class"] ?? "").split(separator: " ")
            if tag.name == "a", classes.contains("result__a") {
                if let hit = current.flatMap(finished) { hits.append(hit) }
                current = WebHit(title: "", url: target(tag.attributes["href"] ?? "") ?? "", snippet: "")
                reading = (\.title, "a")
            } else if classes.contains("result__snippet"), current != nil {
                reading = (\.snippet, tag.name)
            }
        }
        if hits.count < count, let hit = current.flatMap(finished) { hits.append(hit) }
        return hits
    }

    private static func finished(_ hit: WebHit) -> WebHit? {
        guard !hit.url.isEmpty else { return nil }
        return WebHit(title: SearchBackends.line(hit.title, max: 200), url: hit.url,
                         snippet: SearchBackends.line(hit.snippet, max: 400))
    }

    /// The real address behind DuckDuckGo's redirect link (`/l/?uddg=`); ads (`y.js`) and
    /// links back to DuckDuckGo give nil.
    static func target(_ href: String) -> String? {
        let absolute = href.hasPrefix("//") ? "https:" + href : href
        guard let parts = URLComponents(string: absolute) else { return nil }
        let host = parts.host?.lowercased() ?? ""
        if host == "duckduckgo.com" || host.hasSuffix(".duckduckgo.com") {
            guard parts.path == "/l/", let real = parts.queryItems?.first(where: { $0.name == "uddg" })?.value else { return nil }
            return SearchBackends.clean(real).flatMap { URLComponents(string: $0)?.host?.hasSuffix("duckduckgo.com") == true ? nil : $0 }
        }
        return SearchBackends.clean(absolute)
    }
}
