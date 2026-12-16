// WebClient against loopback fixtures: the production address rule refuses the fixture
// itself; a fixture policy that admits only 127.0.0.1 shows that redirects, body caps and
// content types are enforced on the real HTTP path.
import Foundation
import Testing
@testable import DuskCore

/// A resolver with fixed answers; anything else is unknown.
struct StubResolver: HostResolver {
    var answers: [String: [String]]

    func resolve(_ host: String) async throws -> Resolution {
        if let address = IPAddress(host) { return Resolution(addresses: [address], numeric: true) }
        guard let list = answers[host] else { throw WebError.lookup }
        return Resolution(addresses: list.compactMap(IPAddress.init), numeric: false)
    }
}

extension WebPolicy {
    /// `base` over plain http to the fixture's port; besides public addresses only 127.0.0.1.
    static func fixture(_ base: WebPolicy, port: UInt16) -> WebPolicy {
        var policy = base
        policy.schemes = ["http"]
        policy.port = Int(port)
        policy.mayConnect = { host, resolution in
            resolution.addresses == [IPAddress("127.0.0.1")!]
                || PublicAddress.mayConnect(host: host, addresses: resolution.addresses, numeric: resolution.numeric)
        }
        return policy
    }
}

private func html(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> FixtureReply {
    FixtureReply(status: status, mime: "text/html; charset=utf-8", chunks: [text], headers: headers)
}

@Test func aPrivateAddressIsRefusedBeforeAnyConnection() async throws {
    let server = try await FixtureServer { _, _ in html("secret") }
    defer { server.stop() }
    var policy = WebPolicy.pages
    policy.schemes = ["http"]
    policy.port = Int(server.port)
    let client = WebClient(resolver: StubResolver(answers: ["metadata.test": ["169.254.169.254"]]))
    await #expect(throws: WebError.notPublic) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: policy)
    }
    await #expect(throws: WebError.notPublic) {
        try await client.get(URL(string: "http://metadata.test:\(server.port)/")!, policy: policy)
    }
    #expect(server.requests.get.isEmpty)
}

@Test func aRedirectIntoTenSlashEightIsRefused() async throws {
    let port = Locked<UInt16>(0)
    let server = try await FixtureServer { _, _ in
        html("", status: 302, headers: ["Location": "http://10.0.0.1:\(port.get)/inside"])
    }
    defer { server.stop() }
    port.with { $0 = server.port }
    let client = WebClient(resolver: StubResolver(answers: [:]))
    await #expect(throws: WebError.notPublic) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: .fixture(.pages, port: server.port))
    }
    #expect(server.requests.get.count == 1)
}

@Test func aRedirectToANameOnAPrivateNetworkIsRefused() async throws {
    let port = Locked<UInt16>(0)
    let server = try await FixtureServer { _, _ in
        html("", status: 301, headers: ["Location": "http://rebind.test:\(port.get)/"])
    }
    defer { server.stop() }
    port.with { $0 = server.port }
    let client = WebClient(resolver: StubResolver(answers: ["rebind.test": ["10.9.8.7"]]))
    await #expect(throws: WebError.notPublic) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: .fixture(.pages, port: server.port))
    }
}

@Test func redirectsAreFollowedAFewTimesOnly() async throws {
    let server = try await FixtureServer { round, request in
        if request.path == "/loop" { return html("", status: 302, headers: ["Location": "/loop"]) }
        return round == 0 ? html("", status: 307, headers: ["Location": "/page?x=1"]) : html("<p>here</p>")
    }
    defer { server.stop() }
    let client = WebClient(resolver: StubResolver(answers: [:]))
    let policy = WebPolicy.fixture(.pages, port: server.port)
    let page = try await client.get(URL(string: "http://127.0.0.1:\(server.port)/start")!, policy: policy)
    #expect(String(decoding: page.body, as: UTF8.self) == "<p>here</p>")
    #expect(page.url.path() == "/page" && page.mediaType == "text/html" && page.charset == "utf-8")
    #expect(server.requests.get.last?.headers["accept-encoding"] == "identity")
    await #expect(throws: WebError.tooManyRedirects) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/loop")!, policy: policy)
    }
}

/// A redirect to another origin does not carry the caller's credentials; one on the same
/// origin does.
@Test func credentialsStayWithTheirOrigin() async throws {
    let port = Locked<UInt16>(0)
    let server = try await FixtureServer { _, request in
        switch request.path {
        case "/start": html("", status: 302, headers: ["Location": "/same"])
        case "/same": html("", status: 302, headers: ["Location": "http://elsewhere.test:\(port.get)/other"])
        default: html("<p>done</p>")
        }
    }
    defer { server.stop() }
    port.with { $0 = server.port }
    let client = WebClient(resolver: StubResolver(answers: ["elsewhere.test": ["127.0.0.1"]]))
    let headers = ["Authorization": "Bearer k", "X-Subscription-Token": "brave", "Cookie": "s=1", "Accept": "text/html"]
    _ = try await client.get(URL(string: "http://127.0.0.1:\(server.port)/start")!, policy: .fixture(.pages, port: server.port),
                             headers: headers)
    let seen = server.requests.get
    #expect(seen.map(\.path) == ["/start", "/same", "/other"])
    #expect(seen[1].headers["x-subscription-token"] == "brave" && seen[1].headers["authorization"] == "Bearer k")
    for name in ["authorization", "x-subscription-token", "cookie"] { #expect(seen[2].headers[name] == nil, "\(name)") }
    #expect(seen[2].headers["accept"] == "text/html")
    #expect(WebClient.isCredential("X-API-Key") && !WebClient.isCredential("Accept-Language"))
}

@Test func anOversizeBodyIsRefused() async throws {
    let big = String(repeating: "a", count: (2 << 20) + 1)
    let server = try await FixtureServer { _, _ in FixtureReply(mime: "text/plain", chunks: [big]) }
    defer { server.stop() }
    let client = WebClient(resolver: StubResolver(answers: [:]))
    await #expect(throws: WebError.tooLarge) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: .fixture(.pages, port: server.port))
    }
}

@Test func aWrongContentTypeIsRefused() async throws {
    let server = try await FixtureServer { _, _ in FixtureReply(mime: "application/octet-stream", chunks: ["\u{7F}ELF"]) }
    defer { server.stop() }
    let client = WebClient(resolver: StubResolver(answers: [:]))
    await #expect(throws: WebError.contentType("application/octet-stream")) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: .fixture(.pages, port: server.port))
    }
}

@Test func errorStatusesAndSlowServersFail() async throws {
    let server = try await FixtureServer { round, _ in
        round == 0 ? html("gone", status: 404) : FixtureReply(chunks: ["{}"], delay: 2)
    }
    defer { server.stop() }
    let client = WebClient(resolver: StubResolver(answers: [:]))
    var policy = WebPolicy.fixture(.api, port: server.port)
    await #expect(throws: WebError.status(404)) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: policy)
    }
    policy.timeout = .milliseconds(300)
    await #expect(throws: WebError.timeout) {
        try await client.get(URL(string: "http://127.0.0.1:\(server.port)/")!, policy: policy)
    }
}

@Test func onlyHTTPSOnPort443WithoutCredentials() throws {
    let policy = WebPolicy.pages
    #expect(throws: WebError.insecure) { try policy.check(URL(string: "http://example.com/")!) }
    #expect(throws: WebError.insecure) { try policy.check(URL(string: "https://example.com:8443/")!) }
    #expect(throws: WebError.insecure) { try policy.check(URL(string: "ftp://example.com/")!) }
    #expect(throws: WebError.credentials) { try policy.check(URL(string: "https://user:pass@example.com/")!) }
    let checked = try policy.check(URL(string: "HTTPS://example.com:443#top")!)
    #expect(checked.absoluteString == "https://example.com:443/")
}

@Test func plainHTTPReachesOnlyTheUsersOwnNetwork() async throws {
    let client = WebClient(resolver: StubResolver(answers: ["search.example": ["93.184.216.34"]]))
    let policy = WebPolicy.userEndpoint(.api)
    await #expect(throws: WebError.insecure) {
        try await client.get(URL(string: "http://search.example:8080/search")!, policy: policy)
    }
}

@Test func fullAccessReachesTheLANOverPlainHTTPOnAnyPort() throws {
    let policy = WebPolicy.fullAccess(.pages)
    _ = try policy.check(URL(string: "http://nas.local:8080/status")!)
    _ = try policy.check(URL(string: "https://192.168.1.20:8443/")!)
    #expect(throws: WebError.credentials) { try policy.check(URL(string: "http://user:pass@10.0.0.2/")!) }
    #expect(throws: WebError.insecure) { try policy.check(URL(string: "ftp://10.0.0.2/")!) }
    for address in ["192.168.1.20", "10.0.0.2", "172.16.4.1", "127.0.0.1", "93.184.216.34", "fd00::1"] {
        let resolution = Resolution(addresses: [IPAddress(address)!], numeric: true)
        #expect(policy.mayConnect(address, resolution), "\(address)")
        #expect(!WebPolicy.pages.mayConnect(address, resolution) || address == "93.184.216.34", "\(address)")
    }
    #expect(!policy.mayConnect("none.test", Resolution(addresses: [], numeric: false)))
}

@Test func webFetchReachesALANServerOnlyInFullAccess() async throws {
    let server = try await FixtureServer { _, _ in html("<title>NAS</title><p>disk ok</p>") }
    defer { server.stop() }
    let client = WebClient(resolver: StubResolver(answers: ["nas.test": ["127.0.0.1"]]))
    let fetch = WebFetchTool(client: client)
    let arguments = #"{"url":"http://nas.test:\#(server.port)/status"}"#
    // Outside Full access the address is refused before any connection, cached or not.
    await #expect(throws: WebError.insecure) { try await fetch.run(arguments) }
    let page = try await fetch.run(arguments, fullAccess: true)
    #expect(page.contains("disk ok"))
    await #expect(throws: WebError.insecure) { try await fetch.run(arguments) }
    #expect(server.requests.get.count == 1)
}
