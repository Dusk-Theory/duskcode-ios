import Foundation

/// The user's SearXNG: `/search?format=json`. The server is the user's choice, so it may
/// be on their own network (`WebPolicy.userEndpoint`).
struct SearXNG: SearchBackend {
    let base: URL
    let client: WebClient

    var label: String { "SearXNG" }

    func search(_ query: String, count: Int) async throws -> [WebHit] {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw WebError.invalidURL }
        parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + "/search"
        parts.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "json")]
        guard let url = parts.url else { throw WebError.invalidURL }
        let response: WebResponse
        do {
            response = try await client.get(url, policy: .userEndpoint(.api))
        } catch WebError.status(403) {
            throw ConnectorError.setup("The SearXNG server refused JSON output. Its settings must list json in search.formats.")
        } catch WebError.status(429) {
            throw ConnectorError.refused("The SearXNG server is rate limiting searches. Try again later.")
        }
        let results = try SearchBackends.object(response.body)["results"] as? [[String: Any]] ?? []
        return results.prefix(count).compactMap { item in
            guard let url = (item["url"] as? String).flatMap(SearchBackends.clean) else { return nil }
            return WebHit(title: SearchBackends.line(item["title"] as? String ?? "", max: 200), url: url,
                             snippet: SearchBackends.line(item["content"] as? String ?? "", max: 400))
        }
    }
}
