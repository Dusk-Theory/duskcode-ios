// The cold launch, in about a second, once per process: the mark settles in, the greeting
// writes itself (`HandwrittenText`) and its ink fills in, then the rest of the interface rises
// into place. A launch into a chat with messages only fades the interface in; under Reduce
// Motion every piece is one short fade. Each piece starts its own delayed animation when it
// appears, so nothing waits on a timer; a piece that appears after the launch (another chat, a
// new chat) is simply there.
import SwiftUI

/// The timeline, in seconds from the first frame of the launch:
///
/// | piece                             | from | to   |
/// |-----------------------------------|------|------|
/// | mark: fades in, scales from 0.92  | 0    | 0.35 |
/// | greeting: stroke written          | 0.15 | 0.80 |
/// | greeting: ink fills in            | 0.72 | 0.97 |
/// | greeting: stroke fades            | 0.80 | 1.00 |
/// | interface: fades in, rises 10 pt  | 0.70 | 1.10 |
/// | interface of a chat with messages | 0    | 0.35 |
/// | anything under Reduce Motion      | 0    | 0.20 |
///
/// The stroke keeps an even pace, as a hand does, and the ink waits until the last letters
/// are nearly written, so no letter shows before its stroke.
@MainActor
enum Intro {
    static let mark = Animation.smooth(duration: 0.35)
    static let writing = Animation.timingCurve(0.35, 0, 0.65, 1, duration: 0.65).delay(0.15)
    static let ink = Animation.easeInOut(duration: 0.25).delay(0.72)
    static let trace = Animation.easeOut(duration: 0.2).delay(0.8)
    static let interface = Animation.smooth(duration: 0.4).delay(0.7)
    static let quiet = Animation.smooth(duration: 0.35)
    static let still = Animation.easeOut(duration: 0.2)
    /// How far the interface rises.
    static let rise: CGFloat = 10

    /// When the first piece of the launch appeared.
    private static var began: Date?
    /// Pieces that appear this long after the first one belong to the launch too.
    private static let window: TimeInterval = 0.3

    /// A piece appearing now is part of the launch and should play its entrance.
    static var playing: Bool {
        guard let began else { return true }
        return Date().timeIntervalSince(began) < window
    }

    /// Mark the launch as begun, when its first piece appears; later calls change nothing.
    static func begin() {
        if began == nil { began = Date() }
    }
}

/// A piece of the screen with its own entrance in the intro.
enum IntroPiece {
    /// The mark above the greeting.
    case mark
    /// The top bar, the composer, the line under the greeting. `quiet` when the chat opened
    /// with messages, and nothing is written first.
    case interface(quiet: Bool)
}

extension View {
    /// Enter as `piece` of the launch's intro; outside the launch, simply be there.
    func intro(_ piece: IntroPiece) -> some View {
        modifier(IntroEntrance(piece: piece))
    }
}

private struct IntroEntrance: ViewModifier {
    let piece: IntroPiece
    @State private var waiting = Intro.playing
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let travel = waiting && !still
        content
            .opacity(waiting ? 0 : 1)
            .scaleEffect(travel && isMark ? 0.92 : 1)
            .offset(y: travel && !isMark ? Intro.rise : 0)
            .onAppear {
                guard waiting else { return }
                Intro.begin()
                withAnimation(still ? Intro.still : animation) { waiting = false }
            }
    }

    private var isMark: Bool {
        if case .mark = piece { true } else { false }
    }

    private var animation: Animation {
        switch piece {
        case .mark: Intro.mark
        case let .interface(quiet): quiet ? Intro.quiet : Intro.interface
        }
    }
}

/// The greeting of an empty chat in `Dusk.serifItalic(size)`. On the launch it writes itself,
/// its ink fills in under the stroke, and one soft haptic marks the end; otherwise, and under
/// Reduce Motion with a plain fade, it is the `Text` alone. VoiceOver reads it from the start.
struct IntroGreeting: View {
    let text: String
    let size: CGFloat
    let lineSpacing: CGFloat

    @State private var writing = Intro.playing
    @State private var progress: CGFloat = 0
    @State private var ink: Double = Intro.playing ? 0 : 1
    @State private var trace: Double = 1
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Text(text)
            .font(Dusk.serifItalic(size))
            .lineSpacing(lineSpacing)
            .opacity(ink)
            .overlay {
                if writing, !still {
                    HandwrittenText(text, font: .serifItalic(size), lineSpacing: lineSpacing, progress: progress)
                        .opacity(trace)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
            .onAppear(perform: play)
    }

    private func play() {
        guard writing else { return }
        Intro.begin()
        if still {
            withAnimation(Intro.still) { ink = 1 } completion: { writing = false }
            return
        }
        Haptics.prepare(.written)
        withAnimation(Intro.writing) { progress = 1 } completion: { Haptics.play(.written) }
        withAnimation(Intro.ink) { ink = 1 }
        withAnimation(Intro.trace) { trace = 0 } completion: { writing = false }
    }
}
