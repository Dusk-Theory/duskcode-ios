// The app's haptics: one vocabulary of moments (`Haptic`), each with one feel, played through
// UIKit's generators. Crisp and frequent but never a buzz: within 40 ms of the last feel
// only a stronger moment plays, and the Haptics switch in Appearance silences all of them.
import SwiftUI
import UIKit

/// A moment worth feeling, named by what happened rather than by how it feels.
enum Haptic: Equatable {
    /// A button or an icon pressed.
    case tap
    /// A choice among several changed: a row, a segment, a theme, a page, a match.
    case select
    /// One stop of a slider passed under the finger.
    case tick
    /// A switch turned on or off.
    case toggle(on: Bool)
    /// A message left.
    case send
    /// The user stopped a running turn.
    case stop
    /// The answer's first words arrived.
    case firstToken
    /// A turn ended with its answer.
    case complete
    /// Something went through: saved, allowed, done.
    case success
    /// A refusal or something that needs care: deny, end the request, a question waiting.
    case warning
    /// Something failed.
    case error
    /// A long press opened a menu, or a dragged thing crossed the point where it acts.
    case threshold
    /// A panel landed: the drawer opened or closed, a sheet settled.
    case snap
    /// Text went to the pasteboard.
    case copy
    /// Something is about to go, or went: delete, forget, remove.
    case destructive
    /// A key of the terminal's key row.
    case key
    /// A modifier key armed (Ctrl).
    case arm
    /// The launch's greeting finished writing itself.
    case written

    fileprivate enum Feel {
        case impact(UIImpactFeedbackGenerator.FeedbackStyle, CGFloat)
        case selection
        case notification(UINotificationFeedbackGenerator.FeedbackType)
    }

    /// The one feel of each moment.
    fileprivate var feel: Feel {
        switch self {
        case .tap: .impact(.light, 0.6)
        case .select, .tick: .selection
        case let .toggle(on): on ? .impact(.rigid, 0.8) : .impact(.soft, 0.7)
        case .send: .impact(.medium, 0.8)
        case .stop: .impact(.rigid, 1)
        case .firstToken: .impact(.soft, 0.5)
        case .complete, .success: .notification(.success)
        case .warning: .notification(.warning)
        case .error: .notification(.error)
        case .threshold: .impact(.medium, 0.9)
        case .snap: .impact(.rigid, 0.7)
        case .copy: .impact(.rigid, 0.6)
        case .destructive: .impact(.heavy, 0.9)
        case .key: .impact(.light, 0.5)
        case .arm: .impact(.rigid, 0.9)
        case .written: .impact(.soft, 0.6)
        }
    }

    /// How much the moment says, for the rate gate: a stronger one may follow a weaker one
    /// at once (a tap that opens the drawer, then the drawer's snap), not the other way.
    fileprivate var rank: Int {
        switch self {
        case .tap, .select, .tick, .key: 0
        case .toggle, .copy, .firstToken, .written: 1
        case .send, .stop, .threshold, .snap, .destructive, .arm: 2
        case .complete, .success, .warning, .error: 3
        }
    }
}

@MainActor
enum Haptics {
    /// The UserDefaults key of the Haptics switch: a preference of this device, not a
    /// setting of the agent, so it stays out of `Settings` and its backups.
    static let settingKey = "haptics"
    /// The shortest gap between two feels of the same or lower rank.
    private static let gap: CFTimeInterval = 0.04

    private static var last: (time: CFTimeInterval, rank: Int) = (0, 0)
    private static var impacts: [UIImpactFeedbackGenerator.FeedbackStyle: UIImpactFeedbackGenerator] = [:]
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    /// The Haptics switch, on unless the user turned it off.
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    /// Feel `haptic` now, unless the switch is off or a feel as strong just played.
    static func play(_ haptic: Haptic) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        if now - last.time < gap, haptic.rank <= last.rank { return }
        last = (now, haptic.rank)
        switch haptic.feel {
        case let .impact(style, intensity): impact(style).impactOccurred(intensity: intensity)
        case .selection: selection.selectionChanged()
        case let .notification(type): notification.notificationOccurred(type)
        }
    }

    /// Wake the Taptic Engine for a moment about to come (a drag began, a dialog opened), so
    /// it lands without the engine's start-up lag.
    static func prepare(_ haptic: Haptic) {
        guard enabled else { return }
        switch haptic.feel {
        case let .impact(style, _): impact(style).prepare()
        case .selection: selection.prepare()
        case .notification: notification.prepare()
        }
    }

    private static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
        if let generator = impacts[style] { return generator }
        let generator = UIImpactFeedbackGenerator(style: style)
        impacts[style] = generator
        return generator
    }
}

extension View {
    /// Feel `haptic` whenever `trigger` changes.
    func haptic(_ haptic: Haptic, trigger: some Equatable) -> some View {
        onChange(of: trigger) { Haptics.play(haptic) }
    }

    /// Feel what `moment` makes of a change of `trigger` (old, new); nil feels nothing.
    func haptic<T: Equatable>(trigger: T, _ moment: @escaping (T, T) -> Haptic?) -> some View {
        onChange(of: trigger) { old, new in
            if let haptic = moment(old, new) { Haptics.play(haptic) }
        }
    }
}

/// The app's switch: feels its own change, so every `Toggle` under it does.
struct HapticToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .haptic(trigger: configuration.isOn) { _, on in .toggle(on: on) }
    }
}

extension ToggleStyle where Self == HapticToggleStyle {
    static var haptic: HapticToggleStyle { HapticToggleStyle() }
}
