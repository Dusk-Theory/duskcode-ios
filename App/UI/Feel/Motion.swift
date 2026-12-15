// The app's motion: a few springs that feel physical (quick to answer, settling without a
// wobble), entrances that rise a few points into place, and a short fade instead of any
// travel when Reduce Motion is on. Transforms and opacity only, so it stays at 120 Hz.
import SwiftUI
import UIKit

enum Motion {
    /// Small things answering a touch: chips, glyphs, badges, counters.
    static let snappy = Animation.snappy(duration: 0.28)
    /// Things that change size or place: the composer growing, rows coming and going.
    static let smooth = Animation.smooth(duration: 0.34)
    /// Panels that travel: the drawer, a dialog landing.
    static let panel = Animation.spring(response: 0.36, dampingFraction: 0.86)
    /// A press going down: at once.
    static let pressDown = Animation.snappy(duration: 0.12)
    /// A press let go: back up with a little life.
    static let pressUp = Animation.spring(response: 0.3, dampingFraction: 0.62)
    /// Every animation under Reduce Motion: a short fade, nothing travels.
    static let still = Animation.easeOut(duration: 0.16)

    /// `animation`, or `still` under Reduce Motion; for code outside a view's body.
    @MainActor
    static func respecting(_ animation: Animation) -> Animation {
        UIAccessibility.isReduceMotionEnabled ? still : animation
    }
}

/// `withAnimation` that turns into a short fade under Reduce Motion.
@MainActor
func withMotion<Result>(_ animation: Animation, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.respecting(animation), body)
}

/// How a view comes in and goes out.
enum Entrance {
    /// Rises a few points while it fades in: rows, banners, strips.
    case rise
    /// Grows from a little smaller: badges, buttons, menus.
    case pop
}

extension View {
    /// `.animation(_:value:)` that turns into a short fade under Reduce Motion.
    func motion(_ animation: Animation, value: some Equatable) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }

    /// The transition of a view inserted or removed under an animation; a fade under
    /// Reduce Motion.
    func entrance(_ kind: Entrance) -> some View {
        modifier(EntranceModifier(kind: kind))
    }

    /// Rise into place once, when it first appears, if `fresh`; for rows of a lazy list,
    /// which appear again when scrolled back to and must not animate then.
    func arrives(_ fresh: Bool) -> some View {
        modifier(Arrival(fresh: fresh))
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.animation(still ? Motion.still : animation, value: value)
    }
}

private struct EntranceModifier: ViewModifier {
    let kind: Entrance
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.transition(still ? .opacity : transition)
    }

    private var transition: AnyTransition {
        switch kind {
        case .rise: .offset(y: 10).combined(with: .opacity)
        case .pop: .scale(scale: 0.86).combined(with: .opacity)
        }
    }
}

private struct Arrival: ViewModifier {
    let fresh: Bool
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let waiting = fresh && !shown
        content
            .opacity(waiting ? 0 : 1)
            .offset(y: waiting && !still ? 12 : 0)
            .onAppear {
                guard fresh, !shown else { return }
                withAnimation(still ? Motion.still : Motion.smooth) { shown = true }
            }
    }
}
