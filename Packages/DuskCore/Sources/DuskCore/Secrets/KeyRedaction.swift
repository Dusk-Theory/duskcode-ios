// Private keys never reach the model provider. Whatever a tool hands back (command output,
// a file read, a web page, an MCP answer) passes through here before it is stored or sent,
// in every access mode: Full access lets the agent work with ~/.ssh, not ship its keys.
import Foundation

public enum KeyRedaction {
    /// What a key becomes.
    public static let placeholder = "[private key redacted]"

    /// `text` with private key material replaced by `placeholder`:
    /// - a PEM or OpenSSH block from `-----BEGIN … PRIVATE KEY-----` (PGP's `… PRIVATE KEY
    ///   BLOCK` too) to its END line, or to the end of the text when output was cut short;
    /// - the base64 lines above an END line whose BEGIN was cut off;
    /// - the private lines of a PuTTY key file.
    public static func redact(_ text: String) -> String {
        guard text.range(of: "PRIVATE", options: .caseInsensitive) != nil
            || text.range(of: "Private-Lines:", options: .caseInsensitive) != nil else { return text }
        return puttyKeys(orphanEnds(blocks(text)))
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

    // MARK: PuTTY

    /// `Private-Lines: N` and the base64 lines after it, and the `Private-MAC` line.
    private static func puttyKeys(_ text: String) -> String {
        guard text.range(of: "Private-Lines:", options: .caseInsensitive) != nil else { return text }
        var lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces).lowercased()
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

    /// A line of base64 key material, or a PEM header of an encrypted key.
    private static func isKeyLine(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("Proc-Type:") || line.hasPrefix("DEK-Info:") { return true }
        return line.count >= 16 && line.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || "+/=".unicodeScalars.contains(scalar)
        }
    }
}
