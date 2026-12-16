// What `WebClient` may reach and accept: https on 443 to public addresses only (the user's
// own endpoints and Full access widen it), a few redirects each checked again, a body cap,
// a deadline and the content types the caller can use. Errors never carry the URL, since a
// query may hold a secret.
import Foundation

/// Why a web request was refused or failed. `message` is plain English for the model.
public enum WebError: Error, Sendable, Equatable, CustomStringConvertible {
    case invalidURL
    /// Not https, or a port other than 443.
    case insecure
    /// User name or password in the URL.
    case credentials
    case lookup
    /// The host is this device, a private network or a metadata service (CWE-918).
    case notPublic
    case tooManyRedirects
    case tooLarge
    /// The answer's content type is not one the caller takes.
    case contentType(String)
    /// The server answered with an HTTP error status.
    case status(Int)
    case timeout
    case connection
    /// The server's certificate is not valid for the host.
    case certificate
    /// The answer is not well-formed HTTP/1.1, or compressed although identity was asked.
    case malformed

    public var message: String {
        switch self {
        case .invalidURL: "The URL is not valid."
        case .insecure: "Only https URLs on port 443 are allowed."
        case .credentials: "URLs with a user name or password are not allowed."
        case .lookup: "The host name could not be resolved."
        case .notPublic: "The host is on this device or a private network, which is not allowed."
        case .tooManyRedirects: "Too many redirects."
        case .tooLarge: "The answer is too large."
        case let .contentType(type): "The answer's content type (\(type.isEmpty ? "none" : type)) is not supported."
        case let .status(code): "The server answered with HTTP \(code)."
        case .timeout: "The request took too long."
        case .connection: "The connection failed."
        case .certificate: "The server's certificate is not valid for this host."
        case .malformed: "The server's answer could not be read."
        }
    }

    public var description: String { message }
}

/// The limits of one kind of request.
public struct WebPolicy: Sendable {
    /// Redirects followed, each one checked like the first URL.
    public var maxRedirects: Int
    /// Bytes of body accepted; a longer answer fails as `tooLarge`.
    public var maxBody: Int
    /// The whole exchange, redirects included.
    public var timeout: Duration
    /// Media types accepted, lowercased without parameters; `image/*` style wildcards allowed.
    public var contentTypes: Set<String>

    // Transport rules. Only tests and the user's own endpoints (`userEndpoint`) change these.
    /// TLS is spoken for https; plain http reaches only addresses on the user's own network
    /// unless `plainAnywhere`.
    var schemes: Set<String> = ["https"]
    /// Plain http may reach public addresses too (Full access).
    var plainAnywhere = false
    /// nil: any port.
    var port: Int? = 443
    var mayConnect: @Sendable (_ host: String, _ resolution: Resolution) -> Bool = { host, resolution in
        PublicAddress.mayConnect(host: host, addresses: resolution.addresses, numeric: resolution.numeric)
    }

    public init(maxRedirects: Int = 3, maxBody: Int = 2 << 20, timeout: Duration = .seconds(20),
                contentTypes: Set<String>) {
        self.maxRedirects = maxRedirects
        self.maxBody = maxBody
        self.timeout = timeout
        self.contentTypes = contentTypes
    }

    /// Pages `web_fetch` can turn into text.
    public static let pages = WebPolicy(contentTypes: [
        "text/html", "application/xhtml+xml", "text/plain", "text/markdown", "text/csv",
        "application/json", "application/ld+json", "application/xml", "text/xml",
        "application/rss+xml", "application/atom+xml",
    ])

    /// JSON APIs: search backends and Wikimedia.
    public static let api = WebPolicy(contentTypes: ["application/json"])

    /// Raster images (`ImageLoader` checks the bytes again): 8 MiB.
    public static let images = WebPolicy(maxBody: 8 << 20, contentTypes: ImageKind.mediaTypes)

    /// An endpoint the user typed (their SearXNG): https on any port to a public host, or
    /// plain http to their own network as for providers (D4). No redirects: the user named
    /// the server, nobody else picks one.
    public static func userEndpoint(_ base: WebPolicy) -> WebPolicy {
        var policy = base
        policy.maxRedirects = 0
        policy.schemes = ["https", "http"]
        policy.port = nil
        policy.mayConnect = { host, resolution in
            let local = !resolution.addresses.isEmpty
                && resolution.addresses.allSatisfy { LocalNetwork.isLocalAddress($0.description) == true }
            return local || PublicAddress.mayConnect(host: host, addresses: resolution.addresses, numeric: resolution.numeric)
        }
        return policy
    }

    /// Full access (the user's choice for a chat): http or https on any port to whatever the
    /// name resolves to, the user's own network and this device included. Redirects are
    /// followed as by `base`, each checked the same way.
    public static func fullAccess(_ base: WebPolicy) -> WebPolicy {
        var policy = base
        policy.schemes = ["https", "http"]
        policy.port = nil
        policy.plainAnywhere = true
        policy.mayConnect = { _, resolution in !resolution.addresses.isEmpty }
        return policy
    }

    /// Whether `type` (lowercased, without parameters) is accepted.
    func accepts(_ type: String) -> Bool {
        if contentTypes.contains(type) { return true }
        guard let slash = type.firstIndex(of: "/") else { return false }
        return contentTypes.contains(type[..<slash] + "/*")
    }

    /// The URL as this policy takes it: an allowed scheme and port, a host, no credentials
    /// and no fragment (dropped). http is allowed only where the scheme set says so, and
    /// then only to a local address (checked after lookup).
    func check(_ url: URL) throws -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = parts.scheme?.lowercased(), let host = parts.host, !host.isEmpty else {
            throw WebError.invalidURL
        }
        guard parts.user == nil, parts.password == nil else { throw WebError.credentials }
        guard schemes.contains(scheme) else { throw WebError.insecure }
        let defaultPort = scheme == "https" ? 443 : 80
        if let port, (parts.port ?? defaultPort) != port { throw WebError.insecure }
        parts.scheme = scheme
        parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        guard let checked = parts.url, checked.absoluteString.utf8.count <= 8192 else { throw WebError.invalidURL }
        return checked
    }
}
