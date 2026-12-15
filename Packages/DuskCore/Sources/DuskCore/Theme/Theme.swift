// A theme's palette, and the colour arithmetic the contrast rules are checked with. The
// app spreads these few colours over its surfaces; the core only decides which theme is worn.
import Foundation

/// An opaque colour, eight bits a channel, written `0xRRGGBB`.
public struct RGB: Sendable, Equatable, Hashable {
    public var value: UInt32

    public init(_ value: UInt32) {
        self.value = value & 0xFF_FFFF
    }

    public var red: Double { Double((value >> 16) & 0xFF) / 255 }
    public var green: Double { Double((value >> 8) & 0xFF) / 255 }
    public var blue: Double { Double(value & 0xFF) / 255 }

    /// WCAG relative luminance, 0 to 1.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The WCAG contrast ratio of two colours, 1 to 21.
    public func contrast(_ other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The colours of code, one per `SyntaxToken` that is not plain or a diff line.
public struct SyntaxPalette: Sendable, Equatable {
    public var keyword: RGB
    public var function: RGB
    public var type: RGB
    public var string: RGB
    public var number: RGB
    public var comment: RGB
    public var `operator`: RGB
}

/// A theme of the Dusk family (decision D9: the original's catalogue, Dusk Dark first).
public struct Theme: Sendable, Equatable, Identifiable {
    /// What the settings keep.
    public var id: String
    /// What the picker shows. A product name, not translated.
    public var name: String
    public var dark: Bool
    /// The chat column, the page itself.
    public var background: RGB
    /// The side column and code: the deepest surface.
    public var panel: RGB
    /// Cards, inputs, sheets.
    public var surface: RGB
    /// An active row, a pressed card.
    public var raised: RGB
    /// Text that is read.
    public var foreground: RGB
    /// Text that explains it.
    public var secondary: RGB
    /// Text said in passing; still reads on the background.
    public var muted: RGB
    /// The one accent, used rarely.
    public var accent: RGB
    /// Text on a fill of the accent.
    public var onAccent: RGB
    public var success: RGB
    public var warning: RGB
    public var danger: RGB
    public var info: RGB
    public var syntax: SyntaxPalette

    /// The few colours a picker shows of the theme, from the page to its accents.
    public var swatches: [RGB] { [background, foreground, accent, success, danger] }
}
