import Foundation

/// Brave Search API. The key goes in a header, never in the URL.
struct Brave: SearchBackend {
    let key: String
    let client: WebClient

    var label: String { "Brave Search" }

    func search(_ query: String, count: Int) async throws -> [WebHit] {
        var parts = URLComponents(string: ConnectorSettings.braveEndpoint + "/res/v1/web/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: String(min(count, 20)))]
        guard let url = parts.url else { throw WebError.invalidURL }
        let response: WebResponse
        do {
            response = try await client.get(url, policy: .api, headers: ["X-Subscription-Token": key, "Accept": "application/json"])
        } catch let WebError.status(code) where code == 401 || code == 403 {
            throw ConnectorError.refused("Brave Search refused the key. The user can check it in Settings › Connectors.")
        } catch WebError.status(429) {
            throw ConnectorError.refused("Brave Search is rate limiting this key. Try again later.")
        }
        let results = (try SearchBackends.object(response.body)["web"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        return results.prefix(count).compactMap { item in
            guard let url = (item["url"] as? String).flatMap(SearchBackends.clean) else { return nil }
            return WebHit(title: SearchBackends.line(item["title"] as? String ?? "", max: 200), url: url,
                             snippet: SearchBackends.line(HTMLText.markdown(item["description"] as? String ?? "", base: nil).markdown,
                                                          max: 400))
        }
    }
}
