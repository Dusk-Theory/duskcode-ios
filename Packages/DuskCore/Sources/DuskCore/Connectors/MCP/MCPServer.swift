// A remote MCP server the user added in Settings › Connectors: where it is, how its tools
// are named for the model, and which of them are switched off. The key it may need is a
// secret: it lives in the `SecretStore` under `secretName`, bound to `url`, never here.
import Foundation

public struct MCPServer: Codable, Sendable, Equatable, Identifiable {
    /// A lowercase UUID given at the first save.
    public var id: String
    /// The prefix of its tools' names (`name__tool`): `[a-z0-9]` words joined by single
    /// underscores, at most `maxName` characters (`MCPServer.slug` makes one from any text).
    public var name: String
    /// The Streamable HTTP endpoint, e.g. `https://mcp.example.com/mcp`: https on port 443,
    /// or with `local` plain http on the user's own network (D4).
    public var url: String
    public var local: Bool
    /// The header the key goes in, e.g. `Authorization` or `X-API-Key`; "" sends no key.
    /// The OAuth seam: a server that answers 401 without one needs sign-in, which comes later.
    public var header: String
    public var enabled: Bool
    /// The server's own names of the tools switched off.
    public var toolsOff: [String]

    public init(id: String = "", name: String, url: String, local: Bool = false, header: String = "",
                enabled: Bool = true, toolsOff: [String] = []) {
        self.id = id
        self.name = name
        self.url = url
        self.local = local
        self.header = header
        self.enabled = enabled
        self.toolsOff = toolsOff
    }

    /// At most this many servers.
    public static let limit = 8
    public static let maxName = 24
    public static let maxToolsOff = 256

    /// The secret name of the server's key in the `SecretStore`.
    public var secretName: String { "mcp/\(id)" }

    /// The host tool calls go to, lowercased; consent is asked per host, as for providers.
    public var host: String? { URLComponents(string: url)?.host?.lowercased() }

    /// The same server for the tool list: a list fetched for one endpoint and header never
    /// stands for another.
    func sameEndpoint(_ other: MCPServer) -> Bool {
        id == other.id && name == other.name && url == other.url && local == other.local && header == other.header
    }

    /// `text` as a tool-name part: lowercase letters and digits, any run of other
    /// characters one underscore, trimmed and capped at `limit`; "" when nothing is left.
    public static func slug(_ text: String, limit: Int = maxName) -> String {
        var slug = ""
        for scalar in text.lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                slug.unicodeScalars.append(scalar)
            } else if !slug.isEmpty, !slug.hasSuffix("_") {
                slug += "_"
            }
        }
        while slug.hasSuffix("_") { slug.removeLast() }
        return String(slug.prefix(limit)).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    /// `dusk.invalid_mcp` for a name that is not a slug, an endpoint the app may not send to
    /// (https on 443, http only when `local` and on the user's own network), a header name
    /// that is not a plain token or is one the client sets itself, or too many switches.
    public func validate() throws {
        guard !id.isEmpty, id.utf8.count <= 64, !name.isEmpty, name == Self.slug(name),
              url.utf8.count <= 512, toolsOff.count <= Self.maxToolsOff, toolsOff.allSatisfy({ $0.utf8.count <= 128 }),
              Self.isHeaderName(header) else { throw DuskError.invalidMCP }
        do {
            try Settings.checkEndpoint(url, local: local)
        } catch {
            throw DuskError.invalidMCP
        }
        guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "http" || (parts.port ?? 443) == 443 else {
            throw DuskError.invalidMCP
        }
    }

    /// Headers the client sets itself, which a key never replaces.
    static let reserved: Set<String> = [
        "host", "content-type", "content-length", "accept", "accept-encoding", "connection", "transfer-encoding",
        "user-agent", "mcp-session-id", "mcp-protocol-version", "last-event-id", "cookie", "proxy-authorization",
    ]

    /// "" or a token of letters, digits and "-", at most 64, not reserved.
    static func isHeaderName(_ name: String) -> Bool {
        if name.isEmpty { return true }
        let token = name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
        return token && name.utf8.count <= 64 && !reserved.contains(name.lowercased())
    }

    /// A key the header can carry: printable ASCII (spaces inside allowed, for "Bearer …"),
    /// at most 4096 characters; nil otherwise.
    public static func cleanSecret(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 4096, key.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) else {
            return nil
        }
        return key
    }

    /// The header value for `secret`: a bare token in `Authorization` goes as a bearer token.
    func headerValue(_ secret: String) -> String {
        header.lowercased() == "authorization" && !secret.contains(" ") ? "Bearer " + secret : secret
    }
}
