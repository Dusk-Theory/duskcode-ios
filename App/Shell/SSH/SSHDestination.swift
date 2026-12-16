// Where an ssh question comes from, as the sheet shows it. ssh.c hands over the user, the
// host and the port apart, so a user name cannot pose as the host: the host is shown whole
// on a line of its own, and only the user is cut. A host name in another script is shown
// as punycode (RFC 3492), the form a look-alike letter cannot hide in, and a host or an
// address that is this device is told apart: there a program of the agent may be the one
// listening.
import Darwin
import Foundation

struct SSHDestination: Sendable, Equatable {
    static let userLimit = 64

    /// The user, plain and cut to `userLimit`.
    let user: String
    /// The host name exactly as ssh uses it, made visible; never cut.
    let host: String
    let port: Int
    /// The user name has an "@" and reads like a destination of its own.
    let userHasAt: Bool
    /// The host name had letters beyond ASCII or invisible characters; `host` shows them
    /// as punycode or escapes.
    let hostIsUnusual: Bool
    /// The host, or the address ssh reached, is this device.
    let isThisDevice: Bool

    init(user: String, host: String, port: Int, address: String?) {
        self.user = SSHPromptText.plain(user, limit: Self.userLimit)
        userHasAt = user.contains("@")
        (self.host, hostIsUnusual) = Self.visible(host)
        self.port = port
        isThisDevice = Self.isLoopback(host) || address.map(Self.isLoopback) == true
    }

    /// "user@host:port" as one key for the decline counts.
    var key: String { "\(user)@\(host):\(port)" }

    // MARK: Host

    /// Each label of `host` as is when it is printable ASCII, as "xn--…" when it has other
    /// letters, and with "\u{…}" escapes when it has controls, spaces or anything Punycode
    /// would carry along unseen.
    static func visible(_ host: String) -> (text: String, unusual: Bool) {
        var unusual = false
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map { label -> String in
            let scalars = Array(label.unicodeScalars)
            if scalars.allSatisfy(isPrintableASCII) { return String(label) }
            unusual = true
            if scalars.allSatisfy({ isPrintableASCII($0) || isShownLetter($0) }), let code = punycode(scalars) {
                return "xn--" + code
            }
            return scalars.map { isPrintableASCII($0) ? String($0) : "\\u{\(String($0.value, radix: 16))}" }.joined()
        }
        return (labels.joined(separator: "."), unusual)
    }

    private static func isPrintableASCII(_ scalar: Unicode.Scalar) -> Bool {
        (0x21...0x7E).contains(scalar.value)
    }

    /// A scalar beyond ASCII that has a glyph of its own: no control, format or space.
    private static func isShownLetter(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.value > 0x7F else { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .privateUse, .surrogate,
             .unassigned: return false
        default: return true
        }
    }

    /// RFC 3492 encoding of one label; nil if it would overflow (never for a label ssh accepts).
    static func punycode(_ input: [Unicode.Scalar]) -> String? {
        let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700
        func digit(_ value: Int) -> Character {
            Character(Unicode.Scalar(UInt8(value < 26 ? value + 97 : value + 22)))
        }
        func adapt(_ delta: Int, _ count: Int, _ first: Bool) -> Int {
            var delta = first ? delta / damp : delta / 2
            delta += delta / count
            var k = 0
            while delta > ((base - tMin) * tMax) / 2 {
                delta /= base - tMin
                k += base
            }
            return k + (base - tMin + 1) * delta / (delta + skew)
        }
        let codes = input.map { Int($0.value) }
        var output = String(String.UnicodeScalarView(input.filter { $0.value < 0x80 }))
        let basic = output.unicodeScalars.count
        var handled = basic
        if basic > 0 { output.append("-") }
        var n = 0x80, delta = 0, bias = 72
        while handled < codes.count {
            guard let next = codes.filter({ $0 >= n }).min() else { return nil }
            let (step, overflow) = (next - n).multipliedReportingOverflow(by: handled + 1)
            guard !overflow, delta <= Int(Int32.max) - step else { return nil }
            delta += step
            n = next
            for code in codes {
                if code < n { delta += 1 }
                guard code == n else { continue }
                var q = delta, k = base
                while true {
                    let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                    if q < t { break }
                    output.append(digit(t + (q - t) % (base - t)))
                    q = (q - t) / (base - t)
                    k += base
                }
                output.append(digit(q))
                bias = adapt(delta, handled + 1, handled == basic)
                delta = 0
                handled += 1
            }
            delta += 1
            n += 1
        }
        return output
    }

    // MARK: This device

    /// localhost, a name under .localhost, 127/8, 0.0.0.0, ::1, :: or 127/8 mapped into IPv6;
    /// IPv4 in every form inet_aton() reads ("127.1", "2130706433"), as getaddrinfo() does.
    static func isLoopback(_ name: String) -> Bool {
        var text = name.lowercased()
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        if text.hasSuffix(".") { text.removeLast() }
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
        if text == "localhost" || text.hasSuffix(".localhost") { return true }
        var v4 = in_addr()
        if inet_aton(text, &v4) == 1 {
            let address = UInt32(bigEndian: v4.s_addr)
            return address >> 24 == 127 || address == 0
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, text, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: v6) { Array($0) }
        let zeros = bytes[0..<15].allSatisfy { $0 == 0 }
        if zeros, bytes[15] <= 1 { return true }
        let mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
        return mapped && bytes[12] == 127
    }
}
