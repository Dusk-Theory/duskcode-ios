// Transport failures name their cause: each URLError code maps to one diagnostic, unknown
// codes carry their number, and cancellation stays cancellation.
import Foundation
import Testing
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
    let transport = Transport(timeout: 5)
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
