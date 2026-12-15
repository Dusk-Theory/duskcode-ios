// One TCP (and for https, TLS) connection to an address that was already checked. The
// address is pinned: Network.framework never looks the name up again, so DNS rebinding
// between the check and the connect cannot redirect it. The host name goes only into SNI
// and the certificate check, which is evaluated against that name explicitly.
import Foundation
import Network
import Security

final class WebConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "dusk.web.connection")
    private let lock = NSLock()
    private var ended = false

    /// `host` is the name from the URL; `tls` speaks TLS with it as SNI (names only) and as
    /// the name the certificate must be valid for.
    init(address: IPAddress, port: UInt16, host: String, tls: Bool, connectTimeout: Int) {
        let endpointHost: NWEndpoint.Host = switch address {
        case let .v4(bytes): IPv4Address(Data(bytes)).map { .ipv4($0) } ?? .name(address.description, nil)
        case let .v6(bytes): IPv6Address(Data(bytes)).map { .ipv6($0) } ?? .name(address.description, nil)
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = connectTimeout
        let parameters: NWParameters
        if tls {
            parameters = NWParameters(tls: Self.tls(host: host, queue: queue), tcp: tcp)
        } else {
            parameters = NWParameters(tls: nil, tcp: tcp)
        }
        // A system HTTP proxy would resolve the name itself and undo the pinning.
        parameters.preferNoProxies = true
        connection = NWConnection(host: endpointHost, port: NWEndpoint.Port(rawValue: port) ?? .https, using: parameters)
    }

    private static func tls(host: String, queue: DispatchQueue) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        let name = PublicAddress.bare(host)
        if IPAddress(name) == nil { sec_protocol_options_set_tls_server_name(security, name) }
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_add_tls_application_protocol(security, "http/1.1")
        // The peer is an address; the certificate must be valid for the host name.
        sec_protocol_options_set_verify_block(security, { _, trust, complete in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, name as CFString))
            var error: CFError?
            complete(SecTrustEvaluateWithError(trust, &error))
        }, queue)
        return options
    }

    /// Ready, or the reason it never got there.
    func start() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                let once = Once()
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        once.run { done.resume() }
                    case let .failed(error), let .waiting(error):
                        once.run { done.resume(throwing: Self.map(error)) }
                    case .cancelled:
                        once.run { done.resume(throwing: CancellationError()) }
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    func send(_ data: Data) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error { done.resume(throwing: Self.map(error)) } else { done.resume() }
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// The next bytes, or nil once the peer closed.
    func receive() async throws -> Data? {
        if lock.withLock({ ended }) { return nil }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data?, any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, complete, error in
                    if complete { lock.withLock { ended = true } }
                    if let data, !data.isEmpty {
                        done.resume(returning: data)
                    } else if let error {
                        done.resume(throwing: Self.map(error))
                    } else {
                        done.resume(returning: complete ? nil : Data())
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    func cancel() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private static func map(_ error: NWError) -> WebError {
        if case .tls = error { return .certificate }
        return .connection
    }
}

/// Runs its body once, whichever callback comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}
