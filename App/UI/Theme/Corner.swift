// The app's corner radii on one short scale, always with continuous curvature: the G2
// squircle corner iOS draws its own icons and sheets with, so a card, a bubble and a key
// all round the same way. Shapes come from here (`.rounded(.medium)`), not from literals.
import SwiftUI

enum Corner: CGFloat {
    /// Inline labels and tiny marks.
    case tag = 4
    /// Anything nested one step inside a medium card, thumbnails, terminal keys.
    case small = 8
    /// Rows, fields, cards and banners.
    case medium = 12
    /// Panels: the composer card, code blocks, the turn's activity, menus.
    case large = 16
    /// The user's message bubble.
    case bubble = 18
    /// Dialogs over the workspace.
    case dialog = 28
}

extension Shape where Self == RoundedRectangle {
    /// A rounded rectangle of the scale, with continuous corners.
    static func rounded(_ corner: Corner) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: corner.rawValue, style: .continuous)
    }
}

extension View {
    /// Clip to a rounded rectangle of the scale, with continuous corners.
    func rounded(_ corner: Corner) -> some View {
        clipShape(.rounded(corner))
    }
}
