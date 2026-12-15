import SwiftUI

/// The Dusk Dark palette and type.
enum Dusk {
    static let sky = Color(hex: 0x191929)
    static let panel = Color(hex: 0x13131F)
    static let surface = Color(hex: 0x212133)
    static let raised = Color(hex: 0x2B2B3F)
    static let ink = Color(hex: 0xE5DBCD)
    static let secondary = Color(hex: 0xB9B1A8)
    static let muted = Color(hex: 0x9798AB)
    static let amber = Color(hex: 0xEEAC71)
    static let iris = Color(hex: 0xA090E3)
    static let mint = Color(hex: 0x82CCB0)
    static let red = Color(hex: 0xDB7B83)
    static let line = ink.opacity(0.10)

    /// The brand gradient of the "Dusk" wordmark.
    static let brand = LinearGradient(colors: [amber, red, iris], startPoint: .leading, endPoint: .trailing)

    /// Body text. Android sizes are sp; the same numbers are used as points.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// Code, commands and terminal output (`FontFamily.Monospace`).
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// The empty-state greeting: serif italic, 32 with a 40 line height.
    static func serifItalic(_ size: CGFloat = 32) -> Font {
        .system(size: size, design: .serif).italic()
    }

    /// Extra space between lines so that text of `size` gets the Android `lineHeight`.
    static func lineGap(_ size: CGFloat, _ lineHeight: CGFloat) -> CGFloat {
        max(0, lineHeight - size * 1.19)
    }

    /// Width of the drawer and of the iPad sidebar.
    static let drawerWidth: CGFloat = 324
    /// Widest chat column.
    static let columnWidth: CGFloat = 800
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

extension View {
    /// The Material dark scheme of `DuskTheme`: amber accent, ink text on sky, always dark.
    func duskTheme() -> some View {
        self
            .tint(Dusk.amber)
            .foregroundStyle(Dusk.ink)
            .background(Dusk.sky.ignoresSafeArea())
            .preferredColorScheme(.dark)
    }
}

extension View {
    /// Pointer highlight on iPad for a control that draws itself.
    func duskHover() -> some View {
        #if os(iOS)
        hoverEffect(.highlight)
        #else
        self
        #endif
    }

    /// The screens draw their own header, so the system navigation bar stays hidden.
    func hideNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }
}
