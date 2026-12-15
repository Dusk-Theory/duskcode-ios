// Web search behind one protocol (D21): DuckDuckGo's HTML page (experimental), the user's
// SearXNG server, or the Brave Search API with the user's key from the `SecretStore`.
import Foundation

public struct WebHit: Sendable, Equatable {
    public var title: String
    public var url: String
    public var snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

public protocol SearchBackend: Sendable {
    /// The name shown to the model and the user, e.g. "DuckDuckGo (experimental)".
    var label: String { get }
    /// At most `count` results for `query`. Throws `ConnectorError.refused` for a CAPTCHA,
    /// a rate limit or a rejected key, `WebError` for the rest.
    func search(_ query: String, count: Int) async throws -> [WebHit]
}

public enum SearchBackends {
    /// The backend the settings choose. `ConnectorError.setup` when its server or key is missing.
    public static func make(_ settings: ConnectorSettings, secrets: any SecretStore,
                            client: WebClient = WebClient()) throws -> any SearchBackend {
        switch settings.search {
        case .duckduckgo:
            return DuckDuckGo(client: client)
        case .searxng:
            let base = settings.searxng.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty, let url = URL(string: base) else {
                throw ConnectorError.setup("No SearXNG server is set. The user can add one in Settings › Connectors.")
            }
            return SearXNG(base: url, client: client)
        case .brave:
            let key = try? secrets.secret(ConnectorSettings.braveSecret, endpoint: ConnectorSettings.braveEndpoint)
            guard let key, !key.isEmpty else {
                throw ConnectorError.setup("No Brave Search key is saved. The user can add one in Settings › Connectors.")
            }
            return Brave(key: key, client: client)
        }
    }

    /// A result URL worth showing: http(s), a host, no credentials, not too long.
    static func clean(_ text: String) -> String? {
        guard text.utf8.count <= 2048, let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return text
    }

    /// The JSON object of an API answer; `WebError.malformed` for anything else.
    static func object(_ body: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { throw WebError.malformed }
        return object
    }

    /// One line of plain text from a title or snippet, capped.
    static func line(_ text: String, max: Int) -> String {
        String(MarkdownWriter.collapse(Entities.decode(text)).trimmingCharacters(in: .whitespaces).prefix(max))
    }
}
