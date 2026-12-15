// GET over the public internet for the connectors (web_fetch, search, images), safe
// against server-side request forgery (CWE-918):
//
// - https on port 443 only (`WebPolicy.check`);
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
        try await Self.deadline(policy.timeout) {
            try await follow(url, policy: policy, headers: headers)
        }
    }

    private func follow(_ start: URL, policy: WebPolicy, headers: [String: String]) async throws -> WebResponse {
        var url = try policy.check(start)
        for hop in 0...policy.maxRedirects {
            switch try await exchange(url, policy: policy, headers: headers) {
            case let .redirect(location):
                guard hop < policy.maxRedirects else { throw WebError.tooManyRedirects }
                guard let next = URL(string: location, relativeTo: url)?.absoluteURL else { throw WebError.invalidURL }
                url = try policy.check(next)
            case let .answer(head, body):
                return WebResponse(url: url, status: head.status, mediaType: head.mediaType, charset: head.charset, body: body)
            }
        }
        throw WebError.tooManyRedirects
    }

    private enum Outcome {
        case redirect(String)
        case answer(HTTPHead, Data)
    }

    /// One request to one checked address of `url`'s host.
    private func exchange(_ url: URL, policy: WebPolicy, headers: [String: String]) async throws -> Outcome {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let rawHost = parts.host,
              let scheme = parts.scheme else { throw WebError.invalidURL }
        let host = PublicAddress.bare(rawHost)
        let tls = scheme == "https"
        let port = parts.port ?? (tls ? 443 : 80)
        let resolution = try await resolver.resolve(host)
        guard !resolution.addresses.isEmpty else { throw WebError.lookup }
        guard policy.mayConnect(host, resolution) else { throw WebError.notPublic }
        // Plain http never leaves the user's own network.
        if !tls, !resolution.addresses.allSatisfy({ LocalNetwork.isLocalAddress($0.description) == true }) {
            throw WebError.insecure
        }
        var target = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery { target += "?" + query }
        let hostHeader = (host.contains(":") ? "[\(host)]" : host) + (port == (tls ? 443 : 80) ? "" : ":\(port)")
        var fields: [(String, String)] = [("User-Agent", Self.userAgent), ("Accept", accept(policy))]
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            fields.removeAll { $0.0.lowercased() == name.lowercased() }
            fields.append((name, value))
        }
        let request = try HTTPWire.request(target: target, host: hostHeader, headers: fields)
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
            return try await read(connection, policy: policy)
        }
        throw failure
    }

    private func read(_ connection: WebConnection, policy: WebPolicy) async throws -> Outcome {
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
        let encoding = head.values("content-encoding")
        guard encoding.allSatisfy({ $0 == "identity" }) else { throw WebError.malformed }
        guard policy.accepts(head.mediaType) else { throw WebError.contentType(String(head.mediaType.prefix(80))) }
        var body = try BodyReader(framing: try head.framing(), max: policy.maxBody)
        try body.feed(buffer.suffix(from: buffer.startIndex + start))
        while !body.complete {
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
