// The texts of an ssh question, made safe to show. The question itself can come from the
// server (keyboard-interactive) and the user from a planted ~/.ssh/config or the model's
// command line: neither may draw anything but plain text on one line. Control and format
// characters (escape sequences, bidirectional overrides that reorder what follows) become
// spaces, runs of space become one, a letter keeps at most two combining marks (a stack of
// them would draw over the lines around), and each text is capped in Unicode scalars, which
// bounds what is drawn however the scalars combine. The sheet shows them with
// Text(verbatim:), never as Markdown.
import Foundation

enum SSHPromptText {
    static let questionLimit = 300
    static let commandLimit = 500
    /// Combining marks kept on one letter.
    static let markLimit = 2

    static func question(_ raw: String) -> String {
        plain(raw, limit: questionLimit)
    }

    /// The question without the user and host ssh names in it, "(user@host) " before a
    /// keyboard-interactive prompt and "user@host's password: ": the sheet shows the
    /// destination itself, and that host may be a HostKeyAlias rather than the one reached.
    static func question(_ raw: String, user: String) -> String {
        let named = "\(user)@"
        guard !user.isEmpty else { return question(raw) }
        if raw.hasPrefix("(" + named), let close = raw.range(of: ") ", range: raw.index(after: raw.startIndex)..<raw.endIndex) {
            return question(String(raw[close.upperBound...]))
        }
        if raw.hasPrefix(named), raw.hasSuffix("'s password: ") { return "Password:" }
        return question(raw)
    }

    /// One line of at most `limit` Unicode scalars, with "…" when cut.
    static func plain(_ raw: String, limit: Int) -> String {
        var scalars: [Unicode.Scalar] = []
        var lastWasSpace = true
        var marks = 0
        for scalar in raw.unicodeScalars {
            let blank = hidden(scalar) || scalar.properties.isWhitespace
            if blank {
                if !lastWasSpace { scalars.append(" ") }
                marks = 0
            } else if isMark(scalar) {
                marks += 1
                if marks <= markLimit { scalars.append(scalar) }
            } else {
                scalars.append(scalar)
                marks = 0
            }
            lastWasSpace = blank
        }
        if scalars.last == " " { scalars.removeLast() }
        guard scalars.count > limit else { return String(String.UnicodeScalarView(scalars)) }
        return String(String.UnicodeScalarView(scalars.prefix(limit - 1))) + "…"
    }

    /// A mark drawn on the letter before it (Mn, Me).
    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark: true
        default: false
        }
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
