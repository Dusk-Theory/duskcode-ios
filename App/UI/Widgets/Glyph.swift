import SwiftUI

/// A Phosphor icon from Assets.xcassets by its Android drawable name ("arrow_up", "gear_six").
struct Glyph: View {
    let name: String
    var size: CGFloat
    var color: Color

    init(_ name: String, size: CGFloat, color: Color = Dusk.ink) {
        self.name = name
        self.size = size
        self.color = color
    }

    var body: some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

/// An icon button with a 23 pt glyph and an accessibility label.
struct ActionButton: View {
    let icon: String
    let label: String
    var tint: Color = Dusk.ink
    let action: () -> Void

    init(_ icon: String, label: String, tint: Color = Dusk.ink, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Glyph(icon, size: 23, color: tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .duskHover()
        .accessibilityLabel(label)
    }
}
