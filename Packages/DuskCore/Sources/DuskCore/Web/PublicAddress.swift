// Whether the app may connect to an address on someone's word: the model's, a search
// result's or a redirect's. Only public internet passes, never this device, a private
// network, a cloud's metadata service, or a tunnel that could lead to one of them. A port
// of the original's net/public.rs (CWE-918).
//
// The rules are an allowlist: IPv6 must be global unicast (2000::/3) outside the special
// blocks in it, and IPv4 outside every special-purpose block. An IPv4 address carried in
// IPv6, mapped (::ffff:0:0/96) or translated by NAT64 (64:ff9b::/96), is judged as the IPv4
// address it carries; 6to4 (2002::/16) and Teredo are refused, since the address they lead
// to is not the one checked.
//
// 198.18.0.0/15 is not public either: an address written as a number in it is refused.
// Proxies with fake-IP DNS (Surge, Clash and their iOS tunnels) answer every name with an
// address from it and resolve the real one themselves, so a name whose addresses are all
// in that range may be connected to: the proxy's tunnel catches them.
import Foundation

/// An IP address as its network-order bytes: 4 for IPv4, 16 for IPv6.
public enum IPAddress: Hashable, Sendable, CustomStringConvertible {
    case v4([UInt8])
    case v6([UInt8])

    /// A strict literal: dotted quad (no shorthand such as "127.1") or IPv6, brackets allowed.
    public init?(_ text: String) {
        let text = PublicAddress.bare(text)
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            self = .v4(withUnsafeBytes(of: v4) { Array($0) })
            return
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            self = .v6(withUnsafeBytes(of: v6) { Array($0) })
            return
        }
        return nil
    }

    /// The numeric text, for a connection endpoint.
    public var description: String {
        switch self {
        case let .v4(b):
            return b.map(String.init).joined(separator: ".")
        case let .v6(b):
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            var raw = in6_addr()
            withUnsafeMutableBytes(of: &raw) { $0.copyBytes(from: b) }
            guard inet_ntop(AF_INET6, &raw, &buffer, socklen_t(buffer.count)) != nil else { return "::" }
            return String(cString: buffer)
        }
    }
}

public enum PublicAddress {
    /// The most addresses kept of a name; the rest are dropped.
    public static let maxAddresses = 16

    /// An address on the public internet.
    public static func isPublic(_ ip: IPAddress) -> Bool {
        switch ip {
        case let .v4(b): publicV4(b)
        case let .v6(b): carriedV4(b).map(publicV4) ?? publicV6(b)
        }
    }

    /// 198.18.0.0/15, where Clash and Surge put the addresses they answer in fake-IP mode.
    public static func isFakeIP(_ ip: IPAddress) -> Bool {
        guard case let .v4(b) = ip else { return false }
        return b[0] == 198 && (b[1] == 18 || b[1] == 19)
    }

    /// Whether the addresses `host` resolved to may be connected to: some, and all public,
    /// or all a fake-IP proxy's when `host` is a name. `numeric` says the host was written
    /// as a number in any form the resolver accepts ("3323068417" too), so it is no name.
    public static func mayConnect(host: String, addresses: [IPAddress], numeric: Bool? = nil) -> Bool {
        let named = !(numeric ?? (IPAddress(host) != nil))
        return !addresses.isEmpty && (addresses.allSatisfy(isPublic) || named && addresses.allSatisfy(isFakeIP))
    }

    /// A host without the brackets of an IPv6 address in a URL.
    public static func bare(_ host: String) -> String {
        var host = Substring(host)
        if host.hasPrefix("[") { host = host.dropFirst() }
        if host.hasSuffix("]") { host = host.dropLast() }
        return String(host)
    }

    /// The IPv4 address in a mapped (::ffff:0:0/96) or NAT64 (64:ff9b::/96) address.
    static func carriedV4(_ b: [UInt8]) -> [UInt8]? {
        let mapped = b[0..<10].allSatisfy { $0 == 0 } && b[10] == 0xFF && b[11] == 0xFF
        let nat64 = b[0..<12] == [0x00, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0]
        return mapped || nat64 ? Array(b[12..<16]) : nil
    }

    private static func publicV4(_ b: [UInt8]) -> Bool {
        let (a, b, c) = (b[0], b[1], b[2])
        let special = [0, 10, 127].contains(a) || a >= 224
            // Shared address space, used behind carrier NAT.
            || (a == 100 && (64...127).contains(b))
            || (a == 169 && b == 254)
            || (a == 172 && (16...31).contains(b))
            // Protocol assignments, documentation, the 6to4 relay anycast and private.
            || (a == 192 && ((b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99) || b == 168))
            // Benchmarking (where fake-IP proxies answer) and documentation.
            || (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)))
            || (a == 203 && b == 0 && c == 113)
        return !special
    }

    private static func publicV6(_ b: [UInt8]) -> Bool {
        let first = UInt16(b[0]) << 8 | UInt16(b[1])
        let second = UInt16(b[2]) << 8 | UInt16(b[3])
        // Global unicast only: no loopback, link-local, unique local, multicast or others.
        return (first & 0xE000) == 0x2000
            // IETF protocol assignments, Teredo among them, and documentation.
            && !(first == 0x2001 && (second < 0x0200 || second == 0x0DB8))
            // 6to4, which carries an IPv4 address the tunnel leads to.
            && first != 0x2002
            // Documentation.
            && !(first == 0x3FFF && second < 0x1000)
    }
}
