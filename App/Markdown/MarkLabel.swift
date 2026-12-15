// Colour labels (`{{tone: label}}`, parsed by the core's `Marks`): the label's words in
// the tone's colour on a light fill of it. A label is plain text, never a link.
import DuskCore
import SwiftUI

/// The text and fill colours of a tone, as the original draws them: the tone mixed into the
/// text colour on the tone at 14 %; neutral is the secondary text on the raised surface.
func toneColors(_ tone: MarkTone) -> (text: Color, fill: Color) {
    let theme = ThemeStore.shared.theme
    if tone == .neutral { return (Dusk.secondary, Dusk.raised) }
    let hue: RGB = switch tone {
    case .neutral, .info: theme.info
    case .success: theme.success
    case .warning: theme.warning
    case .danger: theme.danger
    case .accent: theme.accent
    }
    return (Color(mix(theme.foreground, hue, 0.65)), Color(hue).opacity(0.14))
}

/// A label inside running text. Thin spaces pad the fill, since an attributed run has no insets.
func markLabel(_ tone: MarkTone, _ text: String) -> AttributedString {
    let (color, fill) = toneColors(tone)
    var piece = AttributedString("\u{2009}" + text + "\u{2009}")
    piece.foregroundColor = color
    piece.backgroundColor = fill
    piece.inlinePresentationIntent = .stronglyEmphasized
    return piece
}

/// A label on its own, with rounded corners.
struct MarkLabel: View {
    let tone: MarkTone
    let text: String

    var body: some View {
        let (color, fill) = toneColors(tone)
        Text(text)
            .font(Dusk.text(13, .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(fill, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// `a` moved toward `b` by `amount`, 0 to 1.
private func mix(_ a: RGB, _ b: RGB, _ amount: Double) -> RGB {
    func channel(_ shift: UInt32) -> UInt32 {
        let x = Double((a.value >> shift) & 0xFF), y = Double((b.value >> shift) & 0xFF)
        return UInt32((x + (y - x) * amount).rounded()) << shift
    }
    return RGB(channel(16) | channel(8) | channel(0))
}
