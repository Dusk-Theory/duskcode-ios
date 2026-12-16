// Plain http only to the user's own network (decision D4): loopback, RFC 1918, link-local
// and unique-local addresses, `localhost` and mDNS `.local` names. Names are resolved
// before a request and every address must be local, so a name cannot point outside.
import Foundation

public enum LocalNetwork {
    /// The host is a local address literal, `localhost` or a `.local` name.
    public static func isLocal(host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") { return true }
        return isLocalAddress(host) ?? false
    }

    /// nil when `text` is not an IP address literal.
    static func isLocalAddress(_ text: String) -> Bool? {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            let b = withUnsafeBytes(of: v4) { Array($0) }
            return b[0] == 127 || b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1]))
                || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            let loopback = b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1
            let mapped = b[0..<10].allSatisfy { $0 == 0 } && b[10] == 0xFF && b[11] == 0xFF
            if mapped { return isLocalAddress("\(b[12]).\(b[13]).\(b[14]).\(b[15])") }
            return loopback || (b[0] & 0xFE) == 0xFC || (b[0] == 0xFE && (b[1] & 0xC0) == 0x80)
        }
        return nil
    }

    /// Resolve `host` and require every address to be local: `dusk.host_not_found` when it
    /// does not resolve, `dusk.cleartext` when an address is outside the local network.
    /// Blocking resolution runs off the caller's thread.
    static func verify(host: String) async throws {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let local = isLocalAddress(host) {
            guard local else { throw DuskError.cleartext }
            return
        }
        let addresses = await Task.detached { resolve(host) }.value
        guard !addresses.isEmpty else { throw DuskError.hostNotFound }
        guard addresses.allSatisfy({ isLocalAddress($0) == true }) else { throw DuskError.cleartext }
    }

    private static func resolve(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var result: [String] = []
        for info in sequence(first: first, next: { $0.pointee.ai_next }) {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(info.pointee.ai_addr, info.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0,
                           NI_NUMERICHOST) == 0 {
                result.append(String(cString: buffer))
            }
        }
        return result
    }
}
