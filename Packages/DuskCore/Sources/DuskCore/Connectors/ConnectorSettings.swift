// What the user chose for the connectors (Settings › Connectors): which tools the model
// gets, which search backend answers (D21), and that backend's server. The Brave key is a
// secret and lives in the `SecretStore`, never here.
import Foundation

public struct ConnectorSettings: Codable, Sendable, Equatable {
    public enum Search: String, Codable, Sendable, CaseIterable {
        /// DuckDuckGo's HTML page: no setup, but it may ask for a CAPTCHA (experimental).
        case duckduckgo
        /// The user's SearXNG server, JSON output.
        case searxng
        /// Brave Search API with the user's key.
        case brave
    }

    public var search: Search
    /// The SearXNG base URL, e.g. `https://search.example.org`; "" when unset.
    public var searxng: String
    public var webFetch: Bool
    public var webSearch: Bool
    /// image_search and display_image.
    public var images: Bool
    public var openURL: Bool

    public init(search: Search = .duckduckgo, searxng: String = "", webFetch: Bool = true, webSearch: Bool = true,
                images: Bool = true, openURL: Bool = true) {
        self.search = search
        self.searxng = searxng
        self.webFetch = webFetch
        self.webSearch = webSearch
        self.images = images
        self.openURL = openURL
    }

    public static let `default` = ConnectorSettings()

    /// The secret name and endpoint binding of the Brave key (`SecretStore`).
    public static let braveSecret = "connector/brave"
    public static let braveEndpoint = "https://api.search.brave.com"

    /// Every field is optional in stored JSON.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ConnectorSettings()
        search = (try? c.decodeIfPresent(Search.self, forKey: .search)) ?? d.search
        searxng = try c.decodeIfPresent(String.self, forKey: .searxng) ?? d.searxng
        webFetch = try c.decodeIfPresent(Bool.self, forKey: .webFetch) ?? d.webFetch
        webSearch = try c.decodeIfPresent(Bool.self, forKey: .webSearch) ?? d.webSearch
        images = try c.decodeIfPresent(Bool.self, forKey: .images) ?? d.images
        openURL = try c.decodeIfPresent(Bool.self, forKey: .openURL) ?? d.openURL
    }

    private enum CodingKeys: String, CodingKey {
        case search, searxng, webFetch, webSearch, images, openURL
    }

    /// `dusk.invalid_connector` for a SearXNG URL that is not https (or http on the user's
    /// own network), carries credentials, a query or a fragment, or is missing while chosen.
    public func validate() throws {
        let url = searxng.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty {
            guard search != .searxng || !webSearch else { throw DuskError.invalidConnector }
            return
        }
        guard url.utf8.count <= 512 else { throw DuskError.invalidConnector }
        do {
            try Settings.checkEndpoint(url, local: true)
        } catch {
            throw DuskError.invalidConnector
        }
    }
}
