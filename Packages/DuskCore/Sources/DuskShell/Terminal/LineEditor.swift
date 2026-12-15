// The line editor of the terminal: ios_system has no tty driver, so the shell itself echoes
// what the user types and lets them edit it before Return, at the prompt and for a running
// command that reads lines (a REPL, `cat`). Each change redraws the input after the prompt
// with plain cursor moves (CR, CUU/CUD, CUF, ED), so a line longer than the screen wraps
// and still edits correctly. The editor only answers keys with text for the terminal and
// events for its owner; it runs nothing itself.
import Foundation

public struct LineEditor: Sendable {
    /// What a key asks of the owner.
    public enum Event: Equatable, Sendable {
        /// Return: the finished line, without a newline.
        case submit(String)
        /// Ctrl-C: the line was abandoned (`^C` is already drawn).
        case interrupt
        /// Ctrl-D on an empty line.
        case endOfInput
        /// Tab.
        case complete
        /// Ctrl-L.
        case clearScreen
        /// ↑ or Ctrl-P, ↓ or Ctrl-N: recall from history.
        case previous, next
        /// PgUp (-1) or PgDn (1): scroll the scrollback.
        case page(Int)
        /// Escape.
        case escape
    }

    /// Text for the terminal and the events of one input.
    public struct Update: Equatable, Sendable {
        public var output = ""
        public var events: [Event] = []
    }

    public private(set) var line: [Character] = []
    /// Insertion point, in characters of `line`.
    public private(set) var cursor = 0
    /// Most characters of input.
    public let limit: Int
    /// Width of the screen in columns.
    public var columns: Int {
        didSet { columns = max(1, columns) }
    }

    /// The prompt this editor printed; nil when the text before the input belongs to a
    /// program (the prompt of a REPL).
    private var prompt: String?
    /// Columns before the input, counted from the start of the prompt's first row.
    private var anchor = 0
    /// Row of the terminal cursor, counted from the prompt's first row.
    private var row = 0

    public init(columns: Int = 80, limit: Int = 8192) {
        self.columns = max(1, columns)
        self.limit = max(1, limit)
    }

    public var text: String { String(line) }

    // MARK: Starting and drawing

    /// Start an empty line after `prompt`, which takes `width` columns; returns the prompt to
    /// print. The prompt must start at the beginning of a row.
    public mutating func start(prompt: String, width: Int) -> String {
        reset(anchor: width)
        self.prompt = prompt
        return prompt + wrapAfterPrompt()
    }

    /// Start an empty line at column `column` of the cursor's row, after text already on
    /// screen. Prints nothing.
    public mutating func start(at column: Int) {
        reset(anchor: max(0, column))
        prompt = nil
    }

    /// Replace the input (history recall, completion) with the cursor at `cursor`, or at
    /// the end when nil.
    public mutating func replace(_ text: String, cursor position: Int? = nil) -> String {
        line = Array(text.filter(Self.printable).prefix(limit))
        cursor = min(position ?? line.count, line.count)
        return refresh()
    }

    /// Remove the prompt and the input from the screen (before other output takes their
    /// place); `redraw()` brings them back. The input stays in the editor.
    public mutating func erase() -> String {
        var out = up(row) + "\r"
        if prompt == nil { out += forward(to: anchor) }
        out += "\u{1B}[J"
        row = prompt == nil ? anchor / columns : 0
        return out
    }

    /// Print the prompt and the input again after `erase()`.
    public mutating func redraw() -> String {
        guard let prompt else { return refresh() }
        return prompt + wrapAfterPrompt() + refresh(fromAnchor: true)
    }

    /// Print `text` on the lines below the input, then the prompt and the input again
    /// (completion candidates, a refused paste).
    public mutating func note(_ text: String) -> String {
        var out = moveToEnd() + "\r\n"
        out += text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        if !text.hasSuffix("\n") { out += "\r\n" }
        // A program's prompt cannot be printed again: the input starts the row.
        if prompt == nil { anchor = 0 }
        if let prompt { out += prompt + wrapAfterPrompt() }
        return out + refresh(fromAnchor: true)
    }

    // MARK: Keys

    /// Handle the keys in `bytes`.
    public mutating func feed(_ bytes: [UInt8]) -> Update {
        var update = Update()
        for key in TerminalKeys.decode(bytes) {
            let next = handle(key)
            update.output += next.output
            update.events += next.events
        }
        return update
    }

    /// Handle one key.
    public mutating func handle(_ key: TerminalKey) -> Update {
        switch key {
        case let .text(text): return draw(insert(text))
        case .enter:
            let done = text
            let out = moveToEnd() + "\r\n"
            reset(anchor: 0)
            return Update(output: out, events: [.submit(done)])
        case .tab: return Update(events: [.complete])
        case .escape: return Update(events: [.escape])
        case .up: return Update(events: [.previous])
        case .down: return Update(events: [.next])
        case .pageUp: return Update(events: [.page(-1)])
        case .pageDown: return Update(events: [.page(1)])
        case .backspace: return draw(deleteBackward())
        case .delete: return draw(deleteForward())
        case .left: return draw(move(to: cursor - 1))
        case .right: return draw(move(to: cursor + 1))
        case .home: return draw(move(to: 0))
        case .end: return draw(move(to: line.count))
        case let .control(letter): return control(letter)
        }
    }

    private mutating func control(_ letter: Character) -> Update {
        switch letter {
        case "a": return draw(move(to: 0))
        case "e": return draw(move(to: line.count))
        case "b": return draw(move(to: cursor - 1))
        case "f": return draw(move(to: cursor + 1))
        case "h": return draw(deleteBackward())
        case "u": return draw(kill(0..<cursor))
        case "k": return draw(kill(cursor..<line.count))
        case "w": return draw(kill(wordStart()..<cursor))
        case "p": return Update(events: [.previous])
        case "n": return Update(events: [.next])
        case "l": return Update(events: [.clearScreen])
        case "c":
            let out = moveToEnd() + "^C\r\n"
            reset(anchor: 0)
            return Update(output: out, events: [.interrupt])
        case "d":
            if line.isEmpty { return Update(events: [.endOfInput]) }
            return draw(deleteForward())
        default:
            return Update()
        }
    }

    // MARK: Editing

    private mutating func insert(_ text: String) -> Bool {
        let added = text.filter(Self.printable).prefix(limit - line.count)
        guard !added.isEmpty else { return false }
        line.insert(contentsOf: added, at: cursor)
        cursor += added.count
        return true
    }

    private mutating func deleteBackward() -> Bool {
        guard cursor > 0 else { return false }
        cursor -= 1
        line.remove(at: cursor)
        return true
    }

    private mutating func deleteForward() -> Bool {
        guard cursor < line.count else { return false }
        line.remove(at: cursor)
        return true
    }

    private mutating func move(to position: Int) -> Bool {
        let clamped = min(max(position, 0), line.count)
        guard clamped != cursor else { return false }
        cursor = clamped
        return true
    }

    private mutating func kill(_ range: Range<Int>) -> Bool {
        guard !range.isEmpty else { return false }
        line.removeSubrange(range)
        cursor = range.lowerBound
        return true
    }

    /// Start of the word before the cursor: blanks, then non-blanks, as Ctrl-W in a shell.
    private func wordStart() -> Int {
        var start = cursor
        while start > 0, line[start - 1].isWhitespace { start -= 1 }
        while start > 0, !line[start - 1].isWhitespace { start -= 1 }
        return start
    }

    private mutating func draw(_ changed: Bool) -> Update {
        Update(output: changed ? refresh() : "")
    }

    private mutating func reset(anchor: Int) {
        line = []
        cursor = 0
        self.anchor = anchor
        // Where the prompt leaves the cursor (`wrapAfterPrompt` included).
        row = anchor / columns
    }

    // MARK: Screen

    /// Redraw the input from the anchor and put the terminal cursor at `cursor`.
    /// `fromAnchor` when the terminal cursor already stands right after the prompt.
    private mutating func refresh(fromAnchor: Bool = false) -> String {
        var out = fromAnchor ? "" : up(row) + "\r" + forward(to: anchor)
        out += "\u{1B}[J" + String(line)
        let end = anchor + Self.width(line[...])
        // At the right margin the cursor waits to wrap; move it to the next row so the rows
        // below are counted the same way the terminal counts them.
        if !line.isEmpty, end % columns == 0 { out += "\r\n" }
        row = end / columns
        return out + place(at: anchor + Self.width(line[..<cursor]))
    }

    /// Move the terminal cursor from row `row` (any column) to absolute column `target`.
    private mutating func place(at target: Int) -> String {
        let targetRow = target / columns
        var out = ""
        if row > targetRow { out += up(row - targetRow) }
        if targetRow > row { out += "\u{1B}[\(targetRow - row)B" }
        out += "\r"
        if target % columns > 0 { out += "\u{1B}[\(target % columns)C" }
        row = targetRow
        return out
    }

    private mutating func moveToEnd() -> String {
        place(at: anchor + Self.width(line[...]))
    }

    /// From the start of the prompt's first row to the anchor.
    private func forward(to column: Int) -> String {
        var out = ""
        if column / columns > 0 { out += "\u{1B}[\(column / columns)B" }
        if column % columns > 0 { out += "\u{1B}[\(column % columns)C" }
        return out
    }

    private func up(_ rows: Int) -> String {
        rows > 0 ? "\u{1B}[\(rows)A" : ""
    }

    /// A prompt that fills its last row leaves the cursor waiting to wrap: start the input
    /// on the next row.
    private func wrapAfterPrompt() -> String {
        anchor > 0 && anchor % columns == 0 ? "\r\n" : ""
    }

    // MARK: Width

    /// Characters the editor keeps: no control characters (C0, DEL, C1).
    static func printable(_ character: Character) -> Bool {
        !character.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }
    }

    /// Columns `text` takes on a terminal.
    public static func width<S: Sequence>(_ text: S) -> Int where S.Element == Character {
        text.reduce(0) { $0 + width(of: $1) }
    }

    /// Columns of one character: 2 for East Asian wide and emoji, 0 for a lone combining
    /// mark, 1 otherwise.
    public static func width(of character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first else { return 0 }
        if scalar.properties.generalCategory == .nonspacingMark || scalar.properties.generalCategory == .enclosingMark {
            return 0
        }
        if scalar.properties.isEmojiPresentation { return 2 }
        if character.unicodeScalars.contains(where: { $0.value == 0xFE0F }), scalar.properties.isEmoji { return 2 }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }
}
