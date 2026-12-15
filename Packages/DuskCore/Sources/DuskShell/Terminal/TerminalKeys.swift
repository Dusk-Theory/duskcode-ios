// Keys of the terminal as the bytes a program reads (xterm sequences) and back. A key of the
// key row becomes the bytes a hardware keyboard would send: cursor keys in normal mode
// (`ESC [ A`) or, while a program asked for application mode, `ESC O A`; Ctrl with a letter
// the control byte. The line editor of the prompt reads its keys back from those bytes, since
// every key, typed or tapped, reaches the shell as bytes from the terminal view.
import Foundation

/// One key of the terminal keyboard.
public enum TerminalKey: Equatable, Sendable {
    /// Printable text: a typed character or a paste.
    case text(String)
    case enter, tab, backspace, delete, escape
    case up, down, left, right, home, end, pageUp, pageDown
    /// Ctrl with a lowercase letter, `control("c")`.
    case control(Character)
}

public enum TerminalKeys {
    private static let escape: UInt8 = 0x1B

    /// The bytes `key` sends. `applicationCursor` is the terminal's cursor-key mode (DECCKM);
    /// `control` is an armed Ctrl: a control byte for a letter, xterm's modifier 5 for the
    /// cursor and page keys.
    public static func bytes(for key: TerminalKey, applicationCursor: Bool, control: Bool = false) -> [UInt8] {
        switch key {
        case let .text(text):
            if control, let first = text.first, text.count == 1, let byte = controlByte(first) { return [byte] }
            return Array(text.utf8)
        case .enter: return [0x0D]
        case .tab: return [0x09]
        case .backspace: return [0x7F]
        case .escape: return [escape]
        case .delete: return tilde(3, control: control)
        case .pageUp: return tilde(5, control: control)
        case .pageDown: return tilde(6, control: control)
        case .up: return cursor("A", application: applicationCursor, control: control)
        case .down: return cursor("B", application: applicationCursor, control: control)
        case .right: return cursor("C", application: applicationCursor, control: control)
        case .left: return cursor("D", application: applicationCursor, control: control)
        case .home: return cursor("H", application: applicationCursor, control: control)
        case .end: return cursor("F", application: applicationCursor, control: control)
        case let .control(letter): return controlByte(letter).map { [$0] } ?? []
        }
    }

    /// The control byte of Ctrl with `character`, as xterm sends it: letters and `@[\]^_` map
    /// to 0x00–0x1F, `?` to DEL, space to NUL, `/` and `-` to 0x1F. nil for anything else.
    public static func controlByte(_ character: Character) -> UInt8? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return ascii - 0x60
        case UInt8(ascii: "@")...UInt8(ascii: "_"): return ascii - 0x40
        case UInt8(ascii: "?"): return 0x7F
        case UInt8(ascii: " "): return 0
        case UInt8(ascii: "/"), UInt8(ascii: "-"): return 0x1F
        default: return nil
        }
    }

    private static func cursor(_ final: Character, application: Bool, control: Bool) -> [UInt8] {
        let code = UInt8(ascii: final.unicodeScalars.first ?? "A")
        if control { return [escape, UInt8(ascii: "["), UInt8(ascii: "1"), UInt8(ascii: ";"), UInt8(ascii: "5"), code] }
        return [escape, application ? UInt8(ascii: "O") : UInt8(ascii: "["), code]
    }

    private static func tilde(_ number: UInt8, control: Bool) -> [UInt8] {
        let digit = UInt8(ascii: "0") + number
        if control { return [escape, UInt8(ascii: "["), digit, UInt8(ascii: ";"), UInt8(ascii: "5"), UInt8(ascii: "~")] }
        return [escape, UInt8(ascii: "["), digit, UInt8(ascii: "~")]
    }

    // MARK: Bytes to keys

    /// The keys in `bytes`, as a terminal view sends them for typing, pasting and the key row.
    /// Sequences the editor has no use for (function keys, mouse reports, focus events,
    /// bracketed-paste markers) are dropped; so are NUL and the other control bytes without a
    /// letter. Invalid UTF-8 becomes U+FFFD.
    public static func decode(_ bytes: [UInt8]) -> [TerminalKey] {
        var keys: [TerminalKey] = []
        var text: [UInt8] = []
        func flush() {
            guard !text.isEmpty else { return }
            keys.append(.text(String(decoding: text, as: UTF8.self)))
            text = []
        }
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte >= 0x20 && byte != 0x7F {
                text.append(byte)
                continue
            }
            flush()
            switch byte {
            case 0x0D:
                keys.append(.enter)
                if index < bytes.count, bytes[index] == 0x0A { index += 1 }
            case 0x0A: keys.append(.enter)
            case 0x09: keys.append(.tab)
            case 0x7F, 0x08: keys.append(.backspace)
            case escape:
                let (key, length) = sequence(bytes, from: index)
                index += length
                if let key { keys.append(key) }
            case 0x01...0x1A:
                keys.append(.control(Character(Unicode.Scalar(byte + 0x60))))
            default:
                break
            }
        }
        flush()
        return keys
    }

    /// The key of the escape sequence whose ESC is just before `start`, and the bytes it
    /// takes after the ESC. A lone ESC is the Escape key.
    private static func sequence(_ bytes: [UInt8], from start: Int) -> (TerminalKey?, Int) {
        guard start < bytes.count else { return (.escape, 0) }
        switch bytes[start] {
        case UInt8(ascii: "O"):
            guard start + 1 < bytes.count else { return (.escape, 0) }
            return (final(bytes[start + 1]), 2)
        case UInt8(ascii: "["):
            var end = start + 1
            var parameters: [UInt8] = []
            while end < bytes.count, (0x20...0x3F).contains(bytes[end]) {
                parameters.append(bytes[end])
                end += 1
            }
            guard end < bytes.count else { return (nil, end - start) }
            let length = end - start + 1
            if bytes[end] == UInt8(ascii: "~") {
                let number = String(decoding: parameters.prefix { $0 != UInt8(ascii: ";") }, as: UTF8.self)
                return (tildeKey(number), length)
            }
            return (final(bytes[end]), length)
        default:
            // Alt with a key: Escape, then the key on its own.
            return (.escape, 0)
        }
    }

    private static func final(_ byte: UInt8) -> TerminalKey? {
        switch byte {
        case UInt8(ascii: "A"): .up
        case UInt8(ascii: "B"): .down
        case UInt8(ascii: "C"): .right
        case UInt8(ascii: "D"): .left
        case UInt8(ascii: "H"): .home
        case UInt8(ascii: "F"): .end
        default: nil
        }
    }

    private static func tildeKey(_ number: String) -> TerminalKey? {
        switch number {
        case "1", "7": .home
        case "4", "8": .end
        case "3": .delete
        case "5": .pageUp
        case "6": .pageDown
        default: nil
        }
    }
}
