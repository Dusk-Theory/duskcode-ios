// Name lookup for `WebClient`: the addresses a host has, looked up once and then pinned, so
// the connection goes to the very address that was checked (no second lookup that a
// rebinding DNS server could answer differently).
import Foundation

/// The addresses of a host and whether it was written as a number.
public struct Resolution: Sendable, Equatable {
    public var addresses: [IPAddress]
    /// The host is an address literal in any form the system resolver accepts, including
    /// "2130706433" and "0x7f.1"; such a host is never treated as a name.
    public var numeric: Bool

    public init(addresses: [IPAddress], numeric: Bool) {
        self.addresses = addresses
        self.numeric = numeric
    }
}

public protocol HostResolver: Sendable {
    /// At most `PublicAddress.maxAddresses` addresses of `host`, unchecked.
    func resolve(_ host: String) async throws -> Resolution
}

/// getaddrinfo off the caller's thread. A lookup that outlives the caller's deadline is
/// abandoned (getaddrinfo cannot be cancelled), not waited for.
public struct SystemResolver: HostResolver {
    public init() {}

    public func resolve(_ host: String) async throws -> Resolution {
        let host = PublicAddress.bare(host)
        let answer = Answer()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                answer.set(done)
                DispatchQueue.global(qos: .userInitiated).async {
                    let numeric = Self.lookup(host, flags: AI_NUMERICHOST)
                    guard let addresses = numeric ?? Self.lookup(host, flags: 0) else {
                        return answer.finish(.failure(WebError.lookup))
                    }
                    answer.finish(.success(Resolution(addresses: addresses, numeric: numeric != nil)))
                }
            }
        } onCancel: {
            answer.finish(.failure(CancellationError()))
        }
    }

    /// Resumes the caller once: with the lookup, or at once when the caller is cancelled.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Resolution, any Error>?
        private var early: Result<Resolution, any Error>?

        func set(_ continuation: CheckedContinuation<Resolution, any Error>) {
            let ready: Result<Resolution, any Error>? = lock.withLock {
                if let early { return early }
                waiting = continuation
                return nil
            }
            if let ready { continuation.resume(with: ready) }
        }

        func finish(_ result: Result<Resolution, any Error>) {
            let continuation: CheckedContinuation<Resolution, any Error>? = lock.withLock {
                if early != nil { return nil }
                early = result
                defer { waiting = nil }
                return waiting
            }
            continuation?.resume(with: result)
        }
    }

    /// nil when the lookup fails.
    private static func lookup(_ host: String, flags: Int32) -> [IPAddress]? {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = flags
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(first) }
        var result: [IPAddress] = []
        for info in sequence(first: first, next: { $0.pointee.ai_next }) where result.count < PublicAddress.maxAddresses {
            guard let address = info.pointee.ai_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
                }
                result.append(.v4(bytes))
            case AF_INET6:
                let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
                }
                result.append(.v6(bytes))
            default:
                continue
            }
        }
        var seen = Set<IPAddress>()
        return result.filter { seen.insert($0).inserted }
    }
}
