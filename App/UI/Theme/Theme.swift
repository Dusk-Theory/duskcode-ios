import DuskCore
import SwiftUI

/// The palette of the worn theme (`ThemeStore`) and the type. The colour names are the
/// app's roles: `amber` is the accent, `iris` the informational colour (links, timing),
/// `mint` success and `red` danger, whatever hue the theme gives them. Reading one in a
/// view's body subscribes the view to theme changes.
enum Dusk {
    static var sky: Color { ThemeStore.shared.palette.background }
    static var panel: Color { ThemeStore.shared.palette.panel }
    static var surface: Color { ThemeStore.shared.palette.surface }
    static var raised: Color { ThemeStore.shared.palette.raised }
    static var ink: Color { ThemeStore.shared.palette.foreground }
    static var secondary: Color { ThemeStore.shared.palette.secondary }
    static var muted: Color { ThemeStore.shared.palette.muted }
    /// The accent: tint, the send button, the selection.
    static var amber: Color { ThemeStore.shared.palette.accent }
    static var accent: Color { ThemeStore.shared.palette.accent }
    /// Text and glyphs on a fill of the accent.
    static var onAccent: Color { ThemeStore.shared.palette.onAccent }
    static var iris: Color { ThemeStore.shared.palette.info }
    static var mint: Color { ThemeStore.shared.palette.success }
    static var red: Color { ThemeStore.shared.palette.danger }
    static var warning: Color { ThemeStore.shared.palette.warning }
    /// Hairlines between surfaces and around cards.
    static var line: Color { ThemeStore.shared.palette.foreground.opacity(0.10) }

    /// The brand gradient of the "Dusk" wordmark.
    static var brand: LinearGradient {
        LinearGradient(colors: [warning, red, accent], startPoint: .leading, endPoint: .trailing)
    }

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

    init(_ rgb: RGB) {
        self.init(hex: rgb.value)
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
