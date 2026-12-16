// The texts of an ssh question, made safe to show. The question itself can come from the
// server (keyboard-interactive) and the destination from a planted ~/.ssh/config or the
// model's command line: neither may draw anything but plain text on one line. Control and
// format characters (escape sequences, bidirectional overrides that reorder what follows)
// become spaces, runs of space become one, and each text is capped. The sheet shows them
// with Text(verbatim:), never as Markdown.
import Foundation

enum SSHPromptText {
    static let questionLimit = 300
    static let destinationLimit = 200
    static let programLimit = 32

    static func question(_ raw: String) -> String {
        plain(raw, limit: questionLimit)
    }

    static func destination(_ raw: String) -> String {
        plain(raw, limit: destinationLimit)
    }

    /// The client's name; "ssh" when it says nothing usable.
    static func program(_ raw: String) -> String {
        let name = plain(raw, limit: programLimit)
        return name.isEmpty ? "ssh" : name
    }

    /// One line of at most `limit` characters, with "…" when cut.
    static func plain(_ raw: String, limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        var lastWasSpace = true
        for scalar in raw.unicodeScalars {
            let blank = hidden(scalar) || scalar.properties.isWhitespace
            if blank {
                if !lastWasSpace { scalars.append(" ") }
            } else {
                scalars.append(scalar)
            }
            lastWasSpace = blank
        }
        let text = String(scalars).trimmingCharacters(in: .whitespaces)
        return text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    /// Control (Cc), format (Cf: bidi overrides, zero-width joiners), separators of lines and
    /// paragraphs, private-use and unassigned scalars.
    private static func hidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: true
        default: false
        }
    }
}
