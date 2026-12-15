// The press of every button the app draws itself: it sinks a little and dims at once, and
// springs back when let go. Big targets sink less than small ones, so a full-width row and a
// 44 pt icon feel the same amount of give. Under Reduce Motion only the dimming stays.
import SwiftUI

struct PressableStyle: ButtonStyle {
    /// How far a press sinks, by the size of the target.
    enum Depth: CGFloat {
        /// Full-width rows and cards.
        case row = 0.98
        /// Buttons, chips, tiles.
        case button = 0.96
        /// Icon buttons and other small targets.
        case icon = 0.88
    }

    var depth = Depth.button

    func makeBody(configuration: Configuration) -> some View {
        Pressed(configuration: configuration, scale: depth.rawValue)
    }
}

extension ButtonStyle where Self == PressableStyle {
    /// Sinks and springs back on a press; `depth` by the size of the target.
    static func pressable(_ depth: PressableStyle.Depth = .button) -> PressableStyle {
        PressableStyle(depth: depth)
    }
}

private struct Pressed: View {
    let configuration: ButtonStyleConfiguration
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let down = configuration.isPressed
        configuration.label
            .scaleEffect(down && !still ? scale : 1)
            .opacity(down ? 0.72 : 1)
            .animation(down ? Motion.pressDown : still ? Motion.still : Motion.pressUp, value: down)
    }
}
