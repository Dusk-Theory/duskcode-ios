// What the shell itself writes to the terminal around commands: the prompt, the command line
// of a run the user did not type, how a run ended, and output that must not act on the
// screen. Output of the user's own typed commands goes to the terminal as it is; output of
// every other run (the agent's, a code block's, the file check) passes `SafeOutput` first,
// which keeps text and colours only (CWE-150): such output cannot move the cursor, retitle
// the window, set the clipboard, answer a terminal query into the prompt or open a link.
import Foundation

/// How a run ended, as the terminal shows it.
public enum CommandEnd: Equatable, Sendable {
    /// Exited with a code.
    case exited(Int32)
    /// Stopped by the user.
    case stopped
    /// Ended without an exit code (time limit, output limit, could not start).
    case failed
}

public enum TerminalText {
    private static let reset = "\u{1B}[0m"

    /// The prompt `user@duskcode ~/folder $ ` (the agent's runs as `agent@…`) in the palette's
    /// green or magenta and blue, and the columns it takes. Palette colours, so a new theme
    /// recolours old prompts too.
    public static func prompt(user: Bool, folder: String) -> (text: String, width: Int) {
        let name = (user ? "user" : "agent") + "@duskcode"
        let path = AnsiParser.plain(WorkingFolder.display(folder)).replacingOccurrences(of: "\n", with: " ")
        let text = "\u{1B}[1;\(user ? 32 : 35)m\(name)\(reset) \u{1B}[1;34m\(path)\(reset) $ "
        return (text, LineEditor.width(name + " " + path + " $ "))
    }

    /// The prompt and command line of a run the user did not type at the prompt.
    public static func commandLine(_ command: String, user: Bool, folder: String) -> String {
        prompt(user: user, folder: folder).text + crlf(AnsiParser.plain(command)) + "\r\n"
    }

    /// What the terminal adds after a run: a red `[exit N]` for a failure, `^C` when the user
    /// stopped it. Nothing for success or for a run without a code (its text says why).
    public static func ending(_ end: CommandEnd) -> String {
        switch end {
        case let .exited(code) where code != 0: "\u{1B}[31m[exit \(code)]\(reset)\r\n"
        case .stopped: "\u{1B}[31m^C\(reset)\r\n"
        default: ""
        }
    }

    /// A notice from the app among a command's output: one line in the palette's red, ended by
    /// a line feed (output, so `crlf` applies later). Escapes in `text` are dropped and its
    /// line breaks become spaces; readers that strip colour (the model) get the plain line.
    public static func alert(_ text: String) -> String {
        let line = AnsiParser.plain(text).replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return "\u{1B}[31m\(line)\(reset)\n"
    }

    /// Line feeds as the terminal needs them: ios_system has no tty driver to turn a
    /// program's `\n` into CR LF.
    public static func crlf(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
    }

    /// `crlf` for raw output bytes: every LF gets a CR before it.
    public static func crlf(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + bytes.count / 16)
        for byte in bytes {
            if byte == 0x0A { out.append(0x0D) }
            out.append(byte)
        }
        return out
    }

    /// What `final` adds to `streamed`: the result text often wraps the streamed output in
    /// a note before ("Timed out\n…") or after ("…\n[Output limit reached]"), or cuts it.
    public static func remainder(_ final: String, after streamed: String) -> String {
        guard !streamed.isEmpty else { return final }
        if final == streamed { return "" }
        if final.hasSuffix(streamed) {
            var note = String(final.dropLast(streamed.count))
            while note.hasSuffix("\n") { note.removeLast() }
            return note
        }
        let common = zip(final.unicodeScalars, streamed.unicodeScalars).prefix { $0 == $1 }.count
        return String(String.UnicodeScalarView(final.unicodeScalars.dropFirst(common)))
    }
}

/// Output made harmless for the screen: parsed by `AnsiParser` (text and SGR only) and
/// written again as text, SGR and CR LF. Lines appear once finished; `finish` flushes the
/// last one.
public struct SafeOutput: Sendable {
    private var parser = AnsiParser()

    public init() {}

    public mutating func feed(_ data: Data) -> String {
        parser.feed(data).map(Self.encode).joined()
    }

    public mutating func feed(_ text: String) -> String {
        parser.feed(text).map(Self.encode).joined()
    }

    /// The unfinished last line, if any.
    public mutating func finish() -> String {
        parser.finish().map(Self.encode) ?? ""
    }

    /// One line as SGR and text, ending with a reset and CR LF.
    static func encode(_ line: AnsiLine) -> String {
        var out = ""
        var current = AnsiStyle.plain
        for run in line.runs {
            if run.style != current {
                out += sgr(run.style)
                current = run.style
            }
            out += run.text
        }
        if current != .plain { out += "\u{1B}[0m" }
        return out + "\r\n"
    }

    static func sgr(_ style: AnsiStyle) -> String {
        var codes = ["0"]
        if style.bold { codes.append("1") }
        if style.dim { codes.append("2") }
        if style.italic { codes.append("3") }
        if style.underline { codes.append("4") }
        if style.inverse { codes.append("7") }
        if let foreground = style.foreground { codes.append(color(foreground, base: 30)) }
        if let background = style.background { codes.append(color(background, base: 40)) }
        return "\u{1B}[" + codes.joined(separator: ";") + "m"
    }

    private static func color(_ color: AnsiColor, base: Int) -> String {
        switch color {
        case let .palette(index) where index < 8: "\(base + Int(index))"
        case let .palette(index) where index < 16: "\(base + 60 + Int(index) - 8)"
        case let .palette(index): "\(base + 8);5;\(index)"
        case let .rgb(r, g, b): "\(base + 8);2;\(r);\(g);\(b)"
        }
    }
}
