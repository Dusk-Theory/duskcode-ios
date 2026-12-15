// Command output as styled lines. Only SGR (colours and text attributes) and the three
// line controls `\r`, `\b` and `\t` take effect; every other escape sequence (cursor moves,
// OSC titles and clipboard, hyperlinks, DCS, APC) and every other control character is
// dropped, so output can never act on the screen or the clipboard (CWE-150). The parser
// keeps no sequence text and caps what it counts, so hostile output cannot grow its state.
import Foundation

/// A colour of the terminal palette: 0–7 standard, 8–15 bright, 16–255 the xterm cube and
/// greys, or a 24-bit colour.
public enum AnsiColor: Hashable, Sendable {
    case palette(UInt8)
    case rgb(UInt8, UInt8, UInt8)
}

/// Text attributes set by SGR. nil colours are the terminal's default.
public struct AnsiStyle: Hashable, Sendable {
    public var foreground: AnsiColor?
    public var background: AnsiColor?
    public var bold = false
    public var dim = false
    public var italic = false
    public var underline = false
    public var inverse = false

    public init(foreground: AnsiColor? = nil, background: AnsiColor? = nil, bold: Bool = false) {
        self.foreground = foreground
        self.background = background
        self.bold = bold
    }

    public static let plain = AnsiStyle()
}

/// Text of one style.
public struct AnsiRun: Equatable, Sendable {
    public internal(set) var text: String
    public internal(set) var style: AnsiStyle
}

/// One line of output: runs of styled text, no control characters, no newline.
public struct AnsiLine: Equatable, Sendable {
    public internal(set) var runs: [AnsiRun] = []

    public init() {}

    init(runs: [AnsiRun]) { self.runs = runs }

    /// The line without styles.
    public var text: String { runs.map(\.text).joined() }
    public var isEmpty: Bool { runs.isEmpty }
}

/// A streaming parser: feed it output in any chunks (UTF-8 split anywhere) and take the
/// finished lines. The unfinished last line stays in `current` until a newline or `finish`.
public struct AnsiParser: Sendable {
    /// Bytes of one escape sequence; a longer one is dropped whole.
    public static let sequenceLimit = 256
    /// Parameters of one SGR sequence; more drops the sequence.
    public static let parameterLimit = 16
    /// Columns of one line; a longer line wraps.
    public static let lineWidth = 4096

    private enum State: Sendable {
        case ground
        case escape
        /// ESC followed by intermediate bytes (`ESC ( B`): wait for the final byte.
        case escapeIntermediate
        /// CSI collecting parameters; `skip` once the sequence is known to be dropped.
        case csi(skip: Bool)
        /// OSC, DCS, SOS, PM or APC: a string ended by BEL or ST.
        case string
        /// ESC inside a string: `\` ends it, anything else starts a new escape.
        case stringEscape
    }

    private struct Cell: Sendable {
        var text: String
        var style: AnsiStyle
    }

    private var state = State.ground
    /// Bytes or scalars of the escape sequence in progress, for the caps.
    private var length = 0
    /// Parameter text of the CSI in progress; at most `sequenceLimit` scalars.
    private var parameters = String.UnicodeScalarView()
    private var csiPrivate = false
    private var csiIntermediate = false
    private var style = AnsiStyle()
    private var cells: [Cell] = []
    private var column = 0
    /// A joiner was written: the next scalar belongs to the same cell.
    private var joinNext = false
    /// The start of a UTF-8 sequence cut by the end of a chunk (at most 3 bytes).
    private var pending: [UInt8] = []

    public init() {}

    /// The line being written.
    public var current: AnsiLine { Self.line(cells) }

    /// Parse a chunk of bytes; returns the lines it finished.
    public mutating func feed(_ data: Data) -> [AnsiLine] {
        var bytes = pending
        bytes.append(contentsOf: data)
        let cut = Self.completePrefix(bytes)
        pending = Array(bytes[cut...])
        return feed(String(decoding: bytes[..<cut], as: UTF8.self))
    }

    /// Parse text; returns the lines it finished.
    public mutating func feed(_ text: String) -> [AnsiLine] {
        var lines: [AnsiLine] = []
        for scalar in text.unicodeScalars {
            if let line = consume(scalar) { lines.append(line) }
        }
        return lines
    }

    /// End of output: the unfinished line, if it has text. Drops a cut UTF-8 sequence and an
    /// open escape sequence.
    public mutating func finish() -> AnsiLine? {
        pending = []
        state = .ground
        guard !cells.isEmpty else { return nil }
        return newline()
    }

    /// `text` as it would appear on screen, without styles: escape sequences and controls
    /// removed, `\r`, `\b` and `\t` applied. What the model and the activity log get.
    public static func plain(_ text: String) -> String {
        var parser = AnsiParser()
        var out = parser.feed(text).map { $0.text + "\n" }.joined()
        out += parser.current.text
        return out
    }

    // MARK: Scalars

    private mutating func consume(_ scalar: Unicode.Scalar) -> AnsiLine? {
        let value = scalar.value
        switch state {
        case .ground:
            return ground(scalar)
        case .escape:
            escape(scalar)
        case .escapeIntermediate:
            if value == 0x1B { begin(.escape) } else if (0x30...0x7E).contains(value) || !limit() { state = .ground }
        case let .csi(skip):
            csi(scalar, skip: skip)
        case .string:
            if value == 0x07 { state = .ground } else if value == 0x1B { state = .stringEscape } else { _ = limit() }
        case .stringEscape:
            if value == 0x5C { state = .ground } else { begin(.escape); escape(scalar) }
        }
        return nil
    }

    private mutating func ground(_ scalar: Unicode.Scalar) -> AnsiLine? {
        switch scalar.value {
        case 0x0A: return newline()
        case 0x0D: column = 0; joinNext = false
        case 0x08: column = max(0, column - 1); joinNext = false
        case 0x09: column = min(Self.lineWidth - 1, (column / 8 + 1) * 8); joinNext = false
        case 0x1B: begin(.escape)
        case 0x00..<0x20, 0x7F, 0x80..<0xA0: break
        default: return write(scalar)
        }
        return nil
    }

    private mutating func escape(_ scalar: Unicode.Scalar) {
        switch scalar.value {
        case 0x5B: // [
            parameters = String.UnicodeScalarView()
            csiPrivate = false
            csiIntermediate = false
            state = .csi(skip: false)
        case 0x5D, 0x50, 0x58, 0x5E, 0x5F: // ] P X ^ _
            state = .string
        case 0x1B: begin(.escape)
        case 0x20...0x2F: state = .escapeIntermediate
        default: state = .ground
        }
    }

    private mutating func csi(_ scalar: Unicode.Scalar, skip: Bool) {
        let value = scalar.value
        switch value {
        case 0x40...0x7E:
            state = .ground
            if !skip, value == 0x6D, !csiPrivate, !csiIntermediate { sgr() } // m
        case 0x30...0x3F:
            guard limit() else { return }
            if skip { return }
            if (0x3C...0x3F).contains(value) { csiPrivate = true }
            parameters.append(scalar)
        case 0x20...0x2F:
            guard limit() else { return }
            csiIntermediate = true
        case 0x1B:
            begin(.escape)
        case 0x18, 0x1A: // CAN, SUB cancel
            state = .ground
        case 0x00..<0x20:
            break
        default:
            // Not part of any sequence: the sequence is malformed and dropped.
            state = .ground
        }
    }

    private mutating func begin(_ next: State) {
        state = next
        length = 0
    }

    /// Count one more scalar of the sequence. Past the limit a CSI is skipped to its final
    /// byte and any other sequence ends. Returns false once over.
    private mutating func limit() -> Bool {
        length += 1
        guard length > Self.sequenceLimit else { return true }
        switch state {
        case .csi: state = .csi(skip: true)
        default: state = .ground
        }
        return false
    }

    // MARK: Lines

    private mutating func write(_ scalar: Unicode.Scalar) -> AnsiLine? {
        let joins = joinNext || scalar.properties.isGraphemeExtend || scalar.properties.isVariationSelector
        joinNext = scalar.value == 0x200D
        if joins, column > 0, column <= cells.count {
            cells[column - 1].text.unicodeScalars.append(scalar)
            return nil
        }
        var wrapped: AnsiLine?
        if column >= Self.lineWidth { wrapped = newline() }
        while cells.count < column { cells.append(Cell(text: " ", style: .plain)) }
        let cell = Cell(text: String(scalar), style: style)
        if column < cells.count { cells[column] = cell } else { cells.append(cell) }
        column += 1
        return wrapped
    }

    private mutating func newline() -> AnsiLine {
        let line = Self.line(cells)
        cells.removeAll(keepingCapacity: true)
        column = 0
        joinNext = false
        return line
    }

    private static func line(_ cells: [Cell]) -> AnsiLine {
        var runs: [AnsiRun] = []
        for cell in cells {
            if let last = runs.indices.last, runs[last].style == cell.style {
                runs[last].text += cell.text
            } else {
                runs.append(AnsiRun(text: cell.text, style: cell.style))
            }
        }
        return AnsiLine(runs: runs)
    }

    /// Length of the longest prefix of `bytes` that does not end inside a UTF-8 sequence.
    private static func completePrefix(_ bytes: [UInt8]) -> Int {
        var index = bytes.count - 1
        var back = 0
        while index >= 0, back < 4 {
            let byte = bytes[index]
            if byte & 0xC0 == 0x80 {
                index -= 1
                back += 1
                continue
            }
            let need = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            return need > bytes.count - index ? index : bytes.count
        }
        return bytes.count
    }

    // MARK: SGR

    /// Apply the collected SGR parameters. A malformed list or one with more than
    /// `parameterLimit` entries is dropped whole.
    private mutating func sgr() {
        let fields = String(parameters).split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count <= Self.parameterLimit else { return }
        var values: [[Int]] = []
        for field in fields {
            var parts: [Int] = []
            for part in field.split(separator: ":", omittingEmptySubsequences: false) {
                if part.isEmpty { parts.append(0); continue }
                guard part.count <= 5, let number = Int(part) else { return }
                parts.append(number)
            }
            values.append(parts)
        }
        var next = style
        var index = 0
        while index < values.count {
            let field = values[index]
            let code = field[0]
            switch code {
            case 0: next = AnsiStyle()
            case 1: next.bold = true
            case 2: next.dim = true
            case 3: next.italic = true
            case 4: next.underline = field.count < 2 || field[1] != 0
            case 7: next.inverse = true
            case 21: next.underline = true
            case 22: next.bold = false; next.dim = false
            case 23: next.italic = false
            case 24: next.underline = false
            case 27: next.inverse = false
            case 30...37: next.foreground = .palette(UInt8(code - 30))
            case 39: next.foreground = nil
            case 40...47: next.background = .palette(UInt8(code - 40))
            case 49: next.background = nil
            case 90...97: next.foreground = .palette(UInt8(code - 90 + 8))
            case 100...107: next.background = .palette(UInt8(code - 100 + 8))
            case 38, 48:
                let (color, used) = Self.extended(values, at: index)
                if let color {
                    if code == 38 { next.foreground = color } else { next.background = color }
                }
                index += used
            default: break
            }
            index += 1
        }
        style = next
    }

    /// The colour of `38`/`48` at `index`, either with colon parts (`38:5:n`, `38:2::r:g:b`)
    /// or in the following fields (`38;5;n`, `38;2;r;g;b`). Returns how many following
    /// fields it used.
    private static func extended(_ values: [[Int]], at index: Int) -> (AnsiColor?, Int) {
        var parts: [Int]
        var used = 0
        if values[index].count > 1 {
            parts = Array(values[index].dropFirst())
            // `38:2::r:g:b` carries an empty colour-space id before the components.
            if parts.first == 2, parts.count == 5 { parts.remove(at: 1) }
        } else {
            parts = values[(index + 1)...].prefix(4).map { $0[0] }
            switch parts.first {
            case 5: used = min(2, parts.count)
            case 2: used = min(4, parts.count)
            default: used = 0
            }
            parts = Array(parts.prefix(used))
        }
        func byte(_ value: Int) -> UInt8? { (0...255).contains(value) ? UInt8(value) : nil }
        switch parts.first {
        case 5:
            guard parts.count >= 2, let n = byte(parts[1]) else { return (nil, used) }
            return (.palette(n), used)
        case 2:
            guard parts.count >= 4, let r = byte(parts[1]), let g = byte(parts[2]), let b = byte(parts[3]) else {
                return (nil, used)
            }
            return (.rgb(r, g, b), used)
        default:
            return (nil, used)
        }
    }
}
