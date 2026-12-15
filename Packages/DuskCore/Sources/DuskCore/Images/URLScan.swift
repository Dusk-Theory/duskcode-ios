// The https URLs written in a piece of text: plain prose, Markdown and JSON (with its `\/`
// and `&` escapes). Linear in the text and bounded by its caps, since the text is a
// tool result and so untrusted. Only a candidate list: `ImageTrust.normalized` decides
// what a URL is.
import Foundation

enum URLScan {
    /// The longest URL kept, as `DuskMarkdownParser.safeLink` allows.
    static let maxURL = 4096

    /// The https URLs in the first `limit` scalars of `text`, in order, at most `count` of
    /// them. A URL that runs into the end of the scanned text when more text followed (the
    /// scan cap, or a result capped before it was stored: `complete` false) may be cut
    /// short and is left out. A URL inside another URL is not listed on its own.
    static func urls(in text: String, limit: Int, count: Int, complete: Bool = true) -> [String] {
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(min(limit, text.utf8.count))
        var whole = complete
        for scalar in text.unicodeScalars {
            if scalars.count == limit { whole = false; break }
            scalars.append(scalar)
        }
        var found: [String] = []
        var index = 0
        while index < scalars.count, found.count < count {
            guard let start = schemeEnd(scalars, at: index) else { index += 1; continue }
            let (url, end) = body(scalars, from: start)
            index = max(end, index + 1)
            if end == scalars.count, !whole { break }
            if let url { found.append(url) }
        }
        return found
    }

    /// Past `https://` (any case, or JSON's `https:\/\/`) at `index`, else nil.
    private static func schemeEnd(_ s: [Unicode.Scalar], at index: Int) -> Int? {
        let word: [Unicode.Scalar] = ["h", "t", "t", "p", "s", ":"]
        guard index + word.count <= s.count else { return nil }
        for (offset, letter) in word.enumerated() where lower(s[index + offset]) != letter { return nil }
        var at = index + word.count
        for _ in 0..<2 {
            if at < s.count, s[at] == "/" {
                at += 1
            } else if at + 1 < s.count, s[at] == "\\", s[at + 1] == "/" {
                at += 2
            } else {
                return nil
            }
        }
        return at
    }

    /// The URL from just past its scheme to its first delimiter, unescaped and trimmed of
    /// the punctuation prose puts after a link; and where the scan stopped.
    private static func body(_ s: [Unicode.Scalar], from start: Int) -> (String?, Int) {
        var out = "https://".unicodeScalars.map { $0 }
        var at = start
        while at < s.count, out.count <= maxURL {
            let scalar = s[at]
            if scalar == "\\" {
                guard let (decoded, width) = escape(s, at: at) else { break }
                out.append(decoded)
                at += width
                continue
            }
            guard allowed(scalar) else { break }
            out.append(scalar)
            at += 1
        }
        guard out.count <= maxURL else { return (nil, at) }
        trim(&out)
        guard out.count > 8 else { return (nil, at) }
        var url = ""
        url.unicodeScalars.append(contentsOf: out)
        return (url, at)
    }

    /// JSON escapes a URL may hold: `\/` and `\uXXXX` of a printable ASCII character.
    private static func escape(_ s: [Unicode.Scalar], at index: Int) -> (Unicode.Scalar, Int)? {
        guard index + 1 < s.count else { return nil }
        if s[index + 1] == "/" { return ("/", 2) }
        guard s[index + 1] == "u", index + 6 <= s.count else { return nil }
        var value: UInt32 = 0
        for scalar in s[(index + 2)..<(index + 6)] {
            guard scalar.isASCII, let digit = UInt32(String(scalar), radix: 16) else { return nil }
            value = value * 16 + digit
        }
        guard let decoded = Unicode.Scalar(value), decoded.isASCII, allowed(decoded) else { return nil }
        return (decoded, 6)
    }

    /// A character a URL in text may hold: printable ASCII but the delimiters around links,
    /// and letters, digits and marks of other scripts (an IRI's path). Spaces, controls and
    /// other punctuation end it.
    private static func allowed(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            return scalar.value > 0x20 && scalar.value < 0x7F && !"\"'<>`\\^{|}".unicodeScalars.contains(scalar)
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// Without the sentence punctuation and Markdown emphasis after a link, and without a
    /// closing bracket that has no opening one in the URL (`[text](https://…)`).
    private static func trim(_ out: inout [Unicode.Scalar]) {
        let trailing = ".,;:!?*_~".unicodeScalars
        var unopened: [Unicode.Scalar: Int] = [")": 0, "]": 0]
        for scalar in out {
            if scalar == "(" { unopened[")", default: 0] -= 1 }
            if scalar == "[" { unopened["]", default: 0] -= 1 }
            if scalar == ")" || scalar == "]" { unopened[scalar, default: 0] += 1 }
        }
        while let last = out.last {
            if trailing.contains(last) {
                out.removeLast()
            } else if let extra = unopened[last], extra > 0 {
                unopened[last] = extra - 1
                out.removeLast()
            } else {
                return
            }
        }
    }

    private static func lower(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        (65...90).contains(scalar.value) ? Unicode.Scalar(scalar.value + 32)! : scalar
    }
}
