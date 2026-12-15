// The terminal session drawn as attributed text: a prompt line per command (the agent's in
// its own colour), the output in ANSI colours, and how the command ended.
import DuskShell
import UIKit

/// Colours and fonts of the terminal, read from the theme worn now. The 16 ANSI colours
/// come in a set for dark themes (tuned to Dusk) and a darker set for light ones.
enum TerminalPalette {
    /// Changes whenever the colours below do; views redraw when it does.
    static var themeID: String { ThemeStore.shared.theme.id }
    static var dark: Bool { ThemeStore.shared.theme.dark }

    static var background: UIColor { UIColor(Dusk.panel) }
    static var ink: UIColor { UIColor(Dusk.ink) }
    static var muted: UIColor { UIColor(Dusk.muted) }
    static var user: UIColor { UIColor(Dusk.mint) }
    static var agent: UIColor { UIColor(Dusk.iris) }
    static var path: UIColor { UIColor(hex: standard[4]) }
    static var error: UIColor { UIColor(Dusk.red) }
    static var waiting: UIColor { UIColor(Dusk.warning) }
    static var cursor: UIColor { UIColor(Dusk.amber) }

    static let fontSize: CGFloat = 14

    static func font(bold: Bool = false, italic: Bool = false) -> UIFont {
        let base = UIFont.monospacedSystemFont(ofSize: fontSize, weight: bold ? .bold : .regular)
        guard italic, let descriptor = base.fontDescriptor.withSymbolicTraits(.traitItalic) else { return base }
        return UIFont(descriptor: descriptor, size: fontSize)
    }

    private static var standard: [UInt32] { dark ? darkStandard : lightStandard }

    private static let darkStandard: [UInt32] = [
        0x3B3B52, 0xDB7B83, 0x82CCB0, 0xEEAC71, 0x7FA6E8, 0xA090E3, 0x7CC8D8, 0xE5DBCD,
        0x6E6F85, 0xF0959C, 0xA3E0C6, 0xF5C79A, 0xA3C1F2, 0xBFB3F0, 0xA2DDE8, 0xFFFFFF,
    ]

    /// Readable on a light panel: white and bright white turn grey.
    private static let lightStandard: [UInt32] = [
        0x24292F, 0xC0392B, 0x1F7A4D, 0x9A6200, 0x2F5FB3, 0x7246C2, 0x1B7C83, 0x6E7781,
        0x57606A, 0xA4262C, 0x1A7F37, 0x7D4E00, 0x1F4E99, 0x5E35A8, 0x166A70, 0x8C959F,
    ]

    static func color(_ color: AnsiColor) -> UIColor {
        switch color {
        case let .rgb(r, g, b):
            return UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        case let .palette(index) where index < 16:
            return UIColor(hex: standard[Int(index)])
        case let .palette(index) where index < 232:
            // The 6×6×6 cube of xterm.
            let levels: [CGFloat] = [0, 95, 135, 175, 215, 255]
            let n = Int(index) - 16
            return UIColor(red: levels[n / 36] / 255, green: levels[n / 6 % 6] / 255, blue: levels[n % 6] / 255, alpha: 1)
        case let .palette(index):
            let level = CGFloat(8 + (Int(index) - 232) * 10) / 255
            return UIColor(white: level, alpha: 1)
        }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Builds the scrollback text. Finished blocks are cached: only the running one is drawn
/// again while output streams.
@MainActor final class ScrollbackText {
    private struct Key: Equatable {
        var lines: Int
        var trimmed: Bool
        var status: TerminalBlock.Status
    }

    private var cache: [Int: (key: Key, text: NSAttributedString)] = [:]
    /// The theme the cached blocks were drawn in.
    private var themeID = ""

    func render(_ session: TerminalSession) -> NSAttributedString {
        if themeID != TerminalPalette.themeID {
            themeID = TerminalPalette.themeID
            cache = [:]
        }
        let out = NSMutableAttributedString()
        var live = Set<Int>()
        for block in session.blocks {
            live.insert(block.id)
            let key = Key(lines: block.lines.count, trimmed: block.trimmed, status: block.status)
            if !block.isRunning, let cached = cache[block.id], cached.key == key {
                out.append(cached.text)
                continue
            }
            let text = Self.render(block)
            if !block.isRunning { cache[block.id] = (key, text) }
            out.append(text)
        }
        cache = cache.filter { live.contains($0.key) }
        return out
    }

    // MARK: One block

    private static func render(_ block: TerminalBlock) -> NSAttributedString {
        let out = NSMutableAttributedString()
        if block.source != .note { out.append(prompt(block)) }
        if block.trimmed { out.append(plain("…\n", color: TerminalPalette.muted)) }
        for line in block.lines {
            out.append(Self.line(line, note: block.source == .note))
            out.append(plain("\n"))
        }
        if !block.tail.isEmpty {
            out.append(Self.line(block.tail, note: false))
            out.append(plain("\n"))
        }
        switch block.status {
        case let .waiting(text):
            out.append(plain(text + "\n", color: TerminalPalette.waiting, italic: true))
        case let .exited(code) where code != 0 && block.source != .note:
            out.append(plain("[exit \(code)]\n", color: TerminalPalette.error))
        case .stopped:
            out.append(plain("^C\n", color: TerminalPalette.error))
        default:
            break
        }
        return out
    }

    /// `user@duskcode ~/project $ command`; the agent's commands as `agent@…`.
    static func promptPrefix(user: Bool, environment: String, folder: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let host = environment == environmentName(true) ? "a-shell" : "duskcode"
        out.append(plain((user ? "user@" : "agent@") + host, color: user ? TerminalPalette.user : TerminalPalette.agent, bold: true))
        out.append(plain(" "))
        out.append(plain(WorkingFolder.display(folder), color: TerminalPalette.path, bold: true))
        out.append(plain(" $ ", color: TerminalPalette.ink))
        return out
    }

    private static func prompt(_ block: TerminalBlock) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString:
            promptPrefix(user: block.source == .user, environment: block.environment, folder: block.folder))
        out.append(plain(block.command + "\n", color: TerminalPalette.ink))
        return out
    }

    private static func line(_ line: AnsiLine, note: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for run in line.runs {
            out.append(NSAttributedString(string: run.text, attributes: attributes(run.style, note: note)))
        }
        return out
    }

    private static func attributes(_ style: AnsiStyle, note: Bool) -> [NSAttributedString.Key: Any] {
        var foreground = style.foreground.map(TerminalPalette.color) ?? (note ? TerminalPalette.muted : TerminalPalette.ink)
        var background = style.background.map(TerminalPalette.color)
        if style.inverse {
            (foreground, background) = (background ?? TerminalPalette.background, foreground)
        }
        if style.dim { foreground = foreground.withAlphaComponent(0.6) }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: TerminalPalette.font(bold: style.bold, italic: style.italic),
            .foregroundColor: foreground,
        ]
        if let background { attributes[.backgroundColor] = background }
        if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    static func plain(_ text: String, color: UIColor = TerminalPalette.ink, bold: Bool = false,
                      italic: Bool = false) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: TerminalPalette.font(bold: bold, italic: italic),
                                                      .foregroundColor: color])
    }
}
