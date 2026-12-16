// GET (and POST, for MCP) over the public internet for the connectors, safe
// against server-side request forgery (CWE-918):
//
// - https on port 443 only (`WebPolicy.check`), unless the policy widens it for the user's
//   own endpoint or a chat in Full access (`WebPolicy.fullAccess`);
// - the host is looked up once, every address must be public (`PublicAddress`), and the
//   connection goes to that checked address (`WebConnection`), so a rebinding DNS answer
//   cannot move it;
// - at most `maxRedirects` redirects, each checked like the first URL;
// - the content type is checked and the body capped before it is read, the whole exchange
//   under one deadline; identity encoding only, so nothing is decompressed.
//
// No cookies, no cache, no proxy. URLs and bodies are never logged.
import Foundation

/// A successful answer.
public struct WebResponse: Sendable {
    /// The URL that answered, after redirects.
    public var url: URL
    public var status: Int
    /// Lowercased, without parameters.
    public var mediaType: String
    public var charset: String?
    public var body: Data
    /// The first value of each header, names lowercased (`mcp-session-id`).
    public var headers: [String: String] = [:]
}

/// What goes out besides the URL: a GET, or a POST of `body`; `until` may end reading a
/// streamed answer (server-sent events) once it holds what the caller waits for.
struct Outgoing: Sendable {
    var body: Data?
    var headers: [String: String]
    var until: (@Sendable (Data) -> Bool)?
}

public struct WebClient: Sendable {
    public static let userAgent = "DuskCode/1.0 (iOS)"

    let resolver: any HostResolver

    public init(resolver: any HostResolver = SystemResolver()) {
        self.resolver = resolver
    }

    /// GET `url` under `policy`. `headers` are added as given (for example an API key; it is
    /// never put in the URL). Throws `WebError` or `CancellationError`.
    public func get(_ url: URL, policy: WebPolicy, headers: [String: String] = [:]) async throws -> WebResponse {
        try await send(url, policy: policy, Outgoing(headers: headers))
    }

    /// POST `body` to `url` under `policy` (the MCP client). `until` is asked with the body
    /// read so far and ends the read early when it says yes: a server-sent event stream may
    /// stay open after the answer the caller needed. A 202 or 204 answer has an empty body.
    public func post(_ url: URL, body: Data, policy: WebPolicy, headers: [String: String] = [:],
                     until: (@Sendable (Data) -> Bool)? = nil) async throws -> WebResponse {
        try await send(url, policy: policy, Outgoing(body: body, headers: headers, until: until))
    }

    private func send(_ url: URL, policy: WebPolicy, _ outgoing: Outgoing) async throws -> WebResponse {
        try await Self.deadline(policy.timeout) {
            try await follow(url, policy: policy, outgoing)
        }
    }

    private func follow(_ start: URL, policy: WebPolicy, _ outgoing: Outgoing) async throws -> WebResponse {
        var url = try policy.check(start)
        var outgoing = outgoing
        for hop in 0...policy.maxRedirects {
            switch try await exchange(url, policy: policy, outgoing) {
            case let .redirect(location):
                guard hop < policy.maxRedirects else { throw WebError.tooManyRedirects }
                guard let next = URL(string: location, relativeTo: url)?.absoluteURL else { throw WebError.invalidURL }
                let checked = try policy.check(next)
                // Credentials were meant for the first origin only (CWE-200).
                if !Self.sameOrigin(url, checked) { outgoing.headers = outgoing.headers.filter { !Self.isCredential($0.key) } }
                url = checked
            case let .answer(head, body):
                var headers: [String: String] = [:]
                for (name, value) in head.headers where headers[name] == nil { headers[name] = value }
                return WebResponse(url: url, status: head.status, mediaType: head.mediaType, charset: head.charset, body: body,
                                   headers: headers)
            }
        }
        throw WebError.tooManyRedirects
    }

    /// Scheme, host and port agree.
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ url: URL) -> Int? { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host()?.lowercased() == b.host()?.lowercased()
            && port(a) == port(b)
    }

    /// A header that carries a credential: Authorization, Cookie, and any API key or token
    /// (Brave's `X-Subscription-Token`, `X-API-Key`).
    static func isCredential(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["authorization", "proxy-authorization", "cookie"].contains(name)
            || ["key", "token", "secret", "auth"].contains { name.contains($0) }
    }

    private enum Outcome {
        case redirect(String)
        case answer(HTTPHead, Data)
    }

    /// One request to one checked address of `url`'s host.
    private func exchange(_ url: URL, policy: WebPolicy, _ outgoing: Outgoing) async throws -> Outcome {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let rawHost = parts.host,
              let scheme = parts.scheme else { throw WebError.invalidURL }
        let host = PublicAddress.bare(rawHost)
        let tls = scheme == "https"
        let port = parts.port ?? (tls ? 443 : 80)
        let resolution = try await resolver.resolve(host)
        guard !resolution.addresses.isEmpty else { throw WebError.lookup }
        guard policy.mayConnect(host, resolution) else { throw WebError.notPublic }
        // Plain http never leaves the user's own network.
        if !tls, !policy.plainAnywhere,
           !resolution.addresses.allSatisfy({ LocalNetwork.isLocalAddress($0.description) == true }) {
            throw WebError.insecure
        }
        var target = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery { target += "?" + query }
        let hostHeader = (host.contains(":") ? "[\(host)]" : host) + (port == (tls ? 443 : 80) ? "" : ":\(port)")
        var fields: [(String, String)] = [("User-Agent", Self.userAgent), ("Accept", accept(policy))]
        for (name, value) in outgoing.headers.sorted(by: { $0.key < $1.key }) {
            fields.removeAll { $0.0.lowercased() == name.lowercased() }
            fields.append((name, value))
        }
        let request = try HTTPWire.request(target: target, host: hostHeader, headers: fields, body: outgoing.body)
        var failure: any Error = WebError.connection
        // The first few addresses in resolver order; each one was checked above.
        for address in resolution.addresses.prefix(3) {
            let connection = WebConnection(address: address, port: UInt16(port), host: host, tls: tls, connectTimeout: 10)
            defer { connection.cancel() }
            do {
                try await connection.start()
            } catch let error as WebError where error == .connection {
                failure = error
                continue
            }
            try await connection.send(request)
            return try await read(connection, policy: policy, until: outgoing.until)
        }
        throw failure
    }

    private func read(_ connection: WebConnection, policy: WebPolicy,
                      until: (@Sendable (Data) -> Bool)?) async throws -> Outcome {
        var buffer = Data()
        var parsed: (HTTPHead, Int)?
        while parsed == nil {
            guard let bytes = try await connection.receive() else { throw WebError.malformed }
            buffer.append(bytes)
            parsed = try HTTPWire.head(buffer)
        }
        guard let (head, start) = parsed else { throw WebError.malformed }
        if [301, 302, 303, 307, 308].contains(head.status) {
            guard let location = head.value("location"), !location.isEmpty else { throw WebError.malformed }
            return .redirect(location)
        }
        guard (200..<300).contains(head.status) else { throw WebError.status(head.status) }
        // Accepted (an MCP notification) or no content: nothing to read or type-check.
        if head.status == 202 || head.status == 204 { return .answer(head, Data()) }
        let encoding = head.values("content-encoding")
        guard encoding.allSatisfy({ $0 == "identity" }) else { throw WebError.malformed }
        guard policy.accepts(head.mediaType) else { throw WebError.contentType(String(head.mediaType.prefix(80))) }
        var body = try BodyReader(framing: try head.framing(), max: policy.maxBody)
        try body.feed(buffer.suffix(from: buffer.startIndex + start))
        while !body.complete {
            if let until, until(body.body) { return .answer(head, body.body) }
            guard let bytes = try await connection.receive() else { break }
            try body.feed(bytes)
        }
        return .answer(head, try body.finish())
    }

    private func accept(_ policy: WebPolicy) -> String {
        policy.contentTypes.sorted().joined(separator: ", ") + ", */*;q=0.1"
    }

    /// `body`, or `WebError.timeout` once `limit` passes; the loser is cancelled.
    static func deadline<T: Sendable>(_ limit: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw WebError.timeout
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw WebError.timeout }
            return first
        }
    }
}
