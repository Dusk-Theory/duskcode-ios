// Colours and font of the terminal, read from the theme worn now. The 16 ANSI colours come in
// a set for dark themes (tuned to Dusk) and a darker set for light ones; the shell's prompt
// uses palette colours (green user, magenta agent, blue folder), so a new theme recolours
// everything already on screen.
import SwiftTerm
import UIKit

enum TerminalPalette {
    /// Changes whenever the colours below do; the screen repaints when it does.
    static var themeID: String { ThemeStore.shared.theme.id }
    static var dark: Bool { ThemeStore.shared.theme.dark }

    static var background: UIColor { UIColor(Dusk.panel) }
    static var ink: UIColor { UIColor(Dusk.ink) }
    static var cursor: UIColor { UIColor(Dusk.amber) }

    static let fontSize: CGFloat = 14

    static func font() -> UIFont {
        UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    /// The 16 ANSI colours of the theme, as SwiftTerm takes them.
    static var ansi: [SwiftTerm.Color] {
        (dark ? darkStandard : lightStandard).map { hex in
            SwiftTerm.Color(red: UInt16((hex >> 16) & 0xFF) * 257, green: UInt16((hex >> 8) & 0xFF) * 257,
                            blue: UInt16(hex & 0xFF) * 257)
        }
    }

    private static let darkStandard: [UInt32] = [
        0x3B3B52, 0xDB7B83, 0x82CCB0, 0xEEAC71, 0x7FA6E8, 0xA090E3, 0x7CC8D8, 0xE5DBCD,
        0x6E6F85, 0xF0959C, 0xA3E0C6, 0xF5C79A, 0xA3C1F2, 0xBFB3F0, 0xA2DDE8, 0xFFFFFF,
    ]

    /// Readable on a light panel: white and bright white turn grey.
    private static let lightStandard: [UInt32] = [
        0x24292F, 0xC0392B, 0x1F7A4D, 0x9A6200, 0x2F5FB3, 0x7246C2, 0x1B7C83, 0x6E7781,
        0x57606A, 0xA4262C, 0x1A7F37, 0x7D4E00, 0x1F4E99, 0x5E35A8, 0x166A70, 0x8C959F,
    ]
}
