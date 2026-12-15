import SwiftUI

/// A Phosphor icon from Assets.xcassets by its Android drawable name ("arrow_up", "gear_six").
/// `Glyph(symbol:)` draws an SF Symbol instead, for the few icons the Phosphor set here lacks.
struct Glyph: View {
    let name: String
    var size: CGFloat
    var color: Color
    var symbol = false

    init(_ name: String, size: CGFloat, color: Color = Dusk.ink) {
        self.name = name
        self.size = size
        self.color = color
    }

    init(symbol: String, size: CGFloat, color: Color = Dusk.ink) {
        self.init(symbol, size: size, color: color)
        self.symbol = true
    }

    var body: some View {
        (symbol ? Image(systemName: name) : Image(name))
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

/// An icon button with a 23 pt glyph and an accessibility label; a press feels `haptic`.
struct ActionButton: View {
    let icon: String
    let label: String
    var tint: Color = Dusk.ink
    var haptic: Haptic?
    let action: () -> Void

    init(_ icon: String, label: String, tint: Color = Dusk.ink, haptic: Haptic? = .tap, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.tint = tint
        self.haptic = haptic
        self.action = action
    }

    var body: some View {
        Button {
            if let haptic { Haptics.play(haptic) }
            action()
        } label: {
            Glyph(icon, size: 23, color: tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(.icon))
        .duskHover()
        .accessibilityLabel(label)
    }
}
