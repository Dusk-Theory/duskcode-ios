// Transport failures name their cause: each URLError code maps to one diagnostic, unknown
// codes carry their number, and cancellation stays cancellation.
import Foundation
import Testing
import Network
@testable import DuskCore

@Test func urlErrorsMapToTheirCause() {
    let table: [(URLError.Code, String)] = [
        (.timedOut, "dusk.server_timeout"),
        (.cannotFindHost, "dusk.host_not_found"),
        (.dnsLookupFailed, "dusk.host_not_found"),
        (.cannotConnectToHost, "dusk.refused"),
        (.notConnectedToInternet, "dusk.offline"),
        (.networkConnectionLost, "dusk.offline"),
        (.dataNotAllowed, "dusk.offline"),
        (.secureConnectionFailed, "dusk.tls"),
        (.serverCertificateHasBadDate, "dusk.tls"),
        (.serverCertificateUntrusted, "dusk.tls"),
        (.serverCertificateHasUnknownRoot, "dusk.tls"),
        (.serverCertificateNotYetValid, "dusk.tls"),
        (.clientCertificateRejected, "dusk.tls"),
        (.clientCertificateRequired, "dusk.tls"),
        (.appTransportSecurityRequiresSecureConnection, "dusk.cleartext"),
        (.badServerResponse, "dusk.network:-1011"),
        (.zeroByteResource, "dusk.network:-1014"),
    ]
    for (code, expected) in table {
        let mapped = Transport.map(URLError(code))
        #expect((mapped as? DuskError)?.code == expected, "\(code.rawValue)")
        #expect((mapped as? DuskError)?.isNetwork == true, "\(code.rawValue)")
    }
}

@Test func cancellationAndOwnErrorsPassThrough() {
    #expect(Transport.map(URLError(.cancelled)) is CancellationError)
    #expect(Transport.map(CancellationError()) is CancellationError)
    #expect(Transport.map(DuskError.tooLarge) as? DuskError == .tooLarge)
    struct Other: Error {}
    #expect(Transport.map(Other()) as? DuskError == .connection)
}

@Test func plainHTTPNeedsALocalServer() throws {
    let transport = try Transport(timeout: 5)
    defer { transport.close() }
    #expect(throws: DuskError.cleartext) { try transport.url("http://example.test/v1", allowsHTTP: false) }
    #expect(throws: DuskError.connection) { try transport.url("ftp://example.test/v1", allowsHTTP: true) }
    #expect(try transport.url("http://127.0.0.1:8765/v1", allowsHTTP: true).port == 8765)
}

/// Names are not resolved here: what a resolver answers depends on the machine's network.
@Test func aPublicAddressIsNotLocal() async {
    await #expect(throws: DuskError.cleartext) { try await LocalNetwork.verify(host: "8.8.8.8") }
    await #expect(throws: Never.self) { try await LocalNetwork.verify(host: "127.0.0.1") }
}

@Test func providerPoolValidationAndPersistence() throws {
    var p = ProviderProfile(id: "one", name: "test", endpoint: "https://example.test", model: "m")
    p.proxyText = " http://localhost:3128\n\nsocks5h://[::1]:1080 \n"
    try p.validate()
    #expect(p.proxies.count == 2)
    #expect(try JSONDecoder().decode(ProviderProfile.self, from: JSONEncoder().encode(p)) == p)
    for scheme in ["http", "httpx", "https", "socks5", "socks5h"] {
        let session = try Transport(timeout: 1, proxies: ["\(scheme)://localhost:1080"])
        defer { session.close() }
        #expect(session.session.configuration.proxyConfigurations.first?.allowFailover == false)
    }
    for bad in ["http://localhost", "http://host:0", "ftp://host:8080", "http://a:b@host:80", "http://x:80/a"] {
        #expect(throws: DuskError.invalidProvider) { try Transport(timeout: 1, proxies: ["http://a:80", bad]) }
    }
}

@Test func modelDiscoveryUsesConnectProxyWithoutForwardingBearer() async throws {
    let proxy = try await FixtureServer { _, _ in .json([:], status: 403) }
    defer { proxy.stop() }
    do {
        _ = try await OpenAIProvider().models(endpoint: "https://provider.invalid/v1", key: "dummy",
                                              proxies: ["http://127.0.0.1:\(proxy.port)"])
        Issue.record("Refused CONNECT succeeded")
    } catch {}
    let request = try #require(proxy.requests.get.first)
    #expect(request.method == "CONNECT")
    #expect(request.path == "provider.invalid:443")
    #expect(request.headers["authorization"] == nil)
}

@Test func objectArgumentsWorkInBothWireModes() async throws {
    let call: [String: Any] = ["function": ["name": "terminal", "arguments": ["command": "pwd"]] as [String: Any]]
    #expect(try OpenAIProvider.commandText(Response.normalizedCall(call)) == "pwd")
    var delta = Response.Completion()
    let event = JSON.string(["choices": [["delta": ["tool_calls": [call]]]]])
    _ = try await delta.line(Array("data: \(event)".utf8), .none)
    #expect(try OpenAIProvider.commandText(delta.calls[0]) == "pwd")
}

@Test func chatProviderOverrideSelectsItsOwnPoolOnSharedEndpoint() {
    var a = ProviderProfile(id: "a", name: "A", endpoint: "https://example.test", model: "m")
    a.proxies = ["socks5://host:1080"]
    var b = a
    b.id = "b"
    b.keyless = true
    b.proxies = ["https://host:443"]
    let settings = Settings(endpoint: a.endpoint, profiles: [a, b], provider: "a")
    let run = TurnSettings.resolve(settings, policy: Policy(provider: "b"), catalog: PromptCatalog(), text: "", window: { _ in nil })
    #expect(run.proxyPool(for: a.endpoint) == b.proxies)
    #expect(CompletionRequest(settings: run, key: "another-profile", history: []).key.isEmpty)
    #expect(settings.proxyPool(for: a.endpoint) == a.proxies)
}

@Test func socksProxyReceivesDestinationHostname() async throws {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: params)
    defer { listener.cancel() }
    let queue = DispatchQueue(label: "dusk.socks.fixture")
    let target = Locked<Data>(Data())
    let host = "provider.invalid"
    let bytes = 7 + host.utf8.count
    listener.newConnectionHandler = { connection in
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 3, maximumLength: 3) { data, _, _, _ in
            guard data == Data([5, 1, 0]) else { connection.cancel(); return }
            connection.send(content: Data([5, 0]), completion: .contentProcessed { _ in
                connection.receive(minimumIncompleteLength: bytes, maximumLength: bytes) { request, _, _, _ in
                    if let request { target.with { $0 = request } }
                    connection.send(content: Data([5, 2, 0, 1, 0, 0, 0, 0, 0, 0]),
                                    completion: .contentProcessed { _ in connection.cancel() })
                }
            })
        }
    }
    listener.start(queue: queue)
    for _ in 0..<100 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
    let port = try #require(listener.port?.rawValue)
    let transport = try Transport(timeout: 3, proxies: ["socks5h://127.0.0.1:\(port)"])
    defer { transport.close() }
    do {
        _ = try await transport.session.data(from: URL(string: "https://provider.invalid/v1")!)
        Issue.record("Denied SOCKS connection succeeded")
    } catch {}
    #expect(target.get == Data([5, 1, 0, 3, UInt8(host.utf8.count)] + Array(host.utf8) + [1, 187]))
}

@Test func inconsistentStreamedCallsFailBeforeExecution() async throws {
    var stream = Response.Completion()
    let first = #"data: {"choices":[{"delta":{"tool_calls":[{"id":"one","index":0}]}}]}"#
    _ = try await stream.line(Array(first.utf8), .none)
    for fragment in [#"{"index":-1}"#, #"{"index":0,"id":"two"}"#] {
        let line = #"data: {"choices":[{"delta":{"tool_calls":[\#(fragment)]}}]}"#
        await #expect(throws: DuskError.invalidCommand) { try await stream.line(Array(line.utf8), .none) }
    }
}
