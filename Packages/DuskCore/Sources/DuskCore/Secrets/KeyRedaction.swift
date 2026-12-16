// Private keys never reach the model provider. Whatever a tool hands back (command output,
// a file read, a web page, an MCP answer) passes through here before it is stored or sent,
// in every access mode: Full access lets the agent work with ~/.ssh, not ship its keys.
import Foundation

public enum KeyRedaction {
    /// What a key becomes.
    public static let placeholder = "[private key redacted]"

    /// `text` with private key material replaced by `placeholder`:
    /// - a PEM or OpenSSH block from `-----BEGIN … PRIVATE KEY-----` (PGP's `… PRIVATE KEY
    ///   BLOCK` too) to its END line, or to the end of the text when output was cut short,
    ///   and the same for SSH.com's `---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----`;
    /// - the base64 lines above an END line whose BEGIN was cut off;
    /// - the private lines of a PuTTY key file;
    /// - a key encoded once more (base64 or hex of a BEGIN line, an OpenSSH key body), an
    ///   age secret key and the value of a WireGuard `PrivateKey =` line, with the key lines
    ///   that follow.
    /// Lines may carry `read_file` numbers, `path:N:` of a search or a diff's `+`/`-`.
    public static func redact(_ text: String) -> String {
        // One pass can bring two pieces of a key together: repeat until nothing changes.
        var text = text
        for _ in 0..<8 where mayHoldKey(text) {
            let next = puttyKeys(orphanEnds(ssh2Blocks(blocks(encodedKeys(text)))))
            if next == text { break }
            text = next
        }
        return text
    }

    /// The text of a whole file is a private key: it starts, after white space, with a
    /// private key BEGIN line, a PuTTY key header or an encoded key. File tools hand back
    /// `placeholder` instead of any of it.
    public static func isKeyFile(_ text: String) -> Bool {
        let head = text.prefix(4096).drop(while: \.isWhitespace)
        if head.hasPrefix("-----BEGIN "), let close = head.dropFirst(11).range(of: "-----") {
            return isPrivate(head.dropFirst(11)[..<close.lowerBound])
        }
        let lowered = head.prefix(64).lowercased()
        return ["---- begin ssh2 encrypted private key", "putty-user-key-file-", "age-secret-key-1"]
            .contains(where: lowered.hasPrefix) || signatures.contains { head.hasPrefix($0) }
    }

    private static func mayHoldKey(_ text: String) -> Bool {
        ["PRIVATE", "Private-Lines:", "PrivateKey", "AGE-SECRET-KEY-1", hexBegin]
            .contains { text.range(of: $0, options: .caseInsensitive) != nil }
            || signatures.contains { text.contains($0) }
    }

    // MARK: PEM and OpenSSH blocks

    private static func blocks(_ text: String) -> String {
        var result = ""
        var rest = text[...]
        while let begin = rest.range(of: "-----BEGIN ", options: .caseInsensitive) {
            guard let close = rest[begin.upperBound...].range(of: "-----"),
                  isPrivate(rest[begin.upperBound..<close.lowerBound]) else {
                // Not a private key: keep it, and look for the next BEGIN right after this one.
                result += rest[..<begin.upperBound]
                rest = rest[begin.upperBound...]
                continue
            }
            let label = rest[begin.upperBound..<close.lowerBound]
            result += rest[..<begin.lowerBound] + placeholder
            let end = rest[close.upperBound...].range(of: "-----END " + label + "-----", options: .caseInsensitive)
            rest = rest[(end?.upperBound ?? rest.endIndex)...]
        }
        return result + rest
    }

    /// A PEM label of a private key: `RSA PRIVATE KEY`, `OPENSSH PRIVATE KEY`, `PRIVATE KEY`,
    /// `ENCRYPTED PRIVATE KEY`, `PGP PRIVATE KEY BLOCK` and the like.
    private static func isPrivate(_ label: Substring) -> Bool {
        let label = label.uppercased()
        return label.count <= 64 && !label.contains(where: \.isNewline)
            && (label.hasSuffix("PRIVATE KEY") || label.hasSuffix("PRIVATE KEY BLOCK"))
    }

    // MARK: Cut-off blocks

    /// An END line of a private key left after `blocks`: its BEGIN was cut off, so the base64
    /// lines (and PEM headers) right above it are key material.
    private static func orphanEnds(_ text: String) -> String {
        guard text.range(of: "-----END ", options: .caseInsensitive) != nil else { return text }
        var lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            guard let close = privateEnd(in: lines[index]) else {
                index += 1
                continue
            }
            var first = index
            while first > 0, isKeyLine(lines[first - 1]) { first -= 1 }
            let tail = String(lines[index][close...])
            // The tail may hold another END line: look at it again.
            lines.replaceSubrange(first...index, with: [placeholder + tail])
            index = first
        }
        return lines.joined(separator: "\n")
    }

    /// Where the first private key END line in `line` ends.
    private static func privateEnd(in line: String) -> String.Index? {
        var from = line.startIndex
        while let end = line[from...].range(of: "-----END ", options: .caseInsensitive) {
            if let close = line[end.upperBound...].range(of: "-----"), isPrivate(line[end.upperBound..<close.lowerBound]) {
                return close.upperBound
            }
            from = end.upperBound
        }
        return nil
    }

    // MARK: SSH.com

    /// `---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----` to its END line, or to the end.
    private static func ssh2Blocks(_ text: String) -> String {
        let begin = "---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----"
        let end = "---- END SSH2 ENCRYPTED PRIVATE KEY ----"
        var result = ""
        var rest = text[...]
        while let start = rest.range(of: begin, options: .caseInsensitive) {
            result += rest[..<start.lowerBound] + placeholder
            let stop = rest[start.upperBound...].range(of: end, options: .caseInsensitive)
            rest = rest[(stop?.upperBound ?? rest.endIndex)...]
        }
        return result + rest
    }

    // MARK: PuTTY

    /// `Private-Lines: N` and the base64 lines after it, and the `Private-MAC` line.
    private static func puttyKeys(_ text: String) -> String {
        guard text.range(of: "Private-Lines:", options: .caseInsensitive) != nil else { return text }
        var lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = content(of: lines[index]).trimmingCharacters(in: .whitespaces).lowercased()
            guard line.hasPrefix("private-lines:") || line.hasPrefix("private-mac:") else {
                index += 1
                continue
            }
            var last = index
            while last + 1 < lines.count, isKeyLine(lines[last + 1]) { last += 1 }
            lines.replaceSubrange(index...last, with: [placeholder])
            index += 1
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Encoded keys

    /// Base64 of `-----BEGIN` and of an OpenSSH key's magic, as they start an encoded key.
    private static let signatures = ["LS0tLS1CRUdJTi", "b3BlbnNzaC1rZXktdjE"]
    /// Hex of `-----BEGIN`.
    private static let hexBegin = "2d2d2d2d2d424547494e"

    /// A line holding an encoded key, an age secret key or a WireGuard private key: each
    /// value goes from where it starts to the end of its run of key characters, and the key
    /// lines after it go too.
    private static func encodedKeys(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            guard let redacted = redactValues(in: lines[index]) else {
                index += 1
                continue
            }
            var last = index
            while last + 1 < lines.count, isKeyLine(lines[last + 1]) { last += 1 }
            lines.replaceSubrange(index...last, with: [redacted])
            index += 1
        }
        return lines.joined(separator: "\n")
    }

    /// `line` with every key value in it replaced, or nil when it holds none.
    private static func redactValues(in line: String) -> String? {
        var result = ""
        var rest = line[...]
        if let value = wireGuardValue(in: line) {
            result += line[..<value]
            rest = line[value...]
            rest = rest[keyRun(rest).endIndex...]
            result += placeholder
        }
        while let start = (signatures.compactMap { rest.range(of: $0)?.lowerBound }
            + [hexBegin, "AGE-SECRET-KEY-1"].compactMap { rest.range(of: $0, options: .caseInsensitive)?.lowerBound }).min() {
            result += rest[..<start] + placeholder
            rest = rest[keyRun(rest[start...]).endIndex...]
        }
        return result.isEmpty ? nil : result + rest
    }

    /// The characters of an encoded key at the start of `text`.
    private static func keyRun(_ text: Substring) -> Substring {
        text.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || "+/=-_".contains($0)) }
    }

    /// Where the value of a WireGuard `PrivateKey = <base64>` line starts.
    private static func wireGuardValue(in line: String) -> String.Index? {
        let body = content(of: line).drop(while: \.isWhitespace)
        guard let key = body.range(of: "PrivateKey", options: [.caseInsensitive, .anchored]),
              let equals = body[key.upperBound...].firstIndex(where: { !$0.isWhitespace }), body[equals] == "=" else {
            return nil
        }
        let value = body[body.index(after: equals)...].drop(while: \.isWhitespace)
        guard !value.isEmpty, !value.hasPrefix(placeholder), !keyRun(value).isEmpty else { return nil }
        return value.startIndex
    }

    // MARK: Lines

    /// `line` without what a tool put in front of the file's text: `read_file`'s number and
    /// tab, a search's `path:N:`, a diff's `+`, `-` or space.
    static func content(of line: String) -> Substring {
        var rest = line[...].drop(while: { $0 == " " })
        if let tab = rest.firstIndex(of: "\t"), !rest[..<tab].isEmpty, rest[..<tab].allSatisfy(\.isNumber) {
            return rest[rest.index(after: tab)...]
        }
        rest = line[...]
        if let colon = rest.firstIndex(of: ":"), !rest[..<colon].contains(" ") || rest[..<colon].contains("/"),
           let second = rest[rest.index(after: colon)...].firstIndex(of: ":") {
            let number = rest[rest.index(after: colon)..<second]
            if !number.isEmpty, number.allSatisfy(\.isNumber) {
                return rest[rest.index(after: second)...].drop(while: { $0 == " " })
            }
        }
        if let first = rest.first, "+- ".contains(first), !rest.hasPrefix("+++"), !rest.hasPrefix("---") {
            return rest.dropFirst()
        }
        return rest
    }

    /// A line of base64 key material, a PEM header of an encrypted key, or a key already
    /// redacted (so one key becomes one placeholder).
    private static func isKeyLine(_ line: String) -> Bool {
        let line = content(of: line).trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("Proc-Type:") || line.hasPrefix("DEK-Info:") || line == placeholder { return true }
        return line.count >= 16 && line.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || "+/=".unicodeScalars.contains(scalar)
        }
    }
}
