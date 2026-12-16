// Which moments of a turn ring, as the original's desktop notifications decide it
// (clients/desktop/src/platform/notify.rs): the turn's end rings once, and each time it
// starts to wait for the user it rings again. Only a turn this app started rings. How an
// alert shows depends on where the user is: `AlertPresentation`.

/// A moment of a turn worth telling the user about.
public enum TurnAlert: String, Sendable, CaseIterable {
    /// The turn finished.
    case done
    /// The turn failed or stopped on an error.
    case failed
    /// A command or tool call waits for the user's approval.
    case approval
    /// The turn paused to ask whether to go on (a checkpoint or a repeat pause).
    case question

    /// The turn is over with this alert.
    public var ends: Bool { self == .done || self == .failed }
}

/// The alerts of one turn at a time. Fed every state change of the turn; answers the alert
/// to deliver now, if any.
public struct TurnAlerts: Sendable, Equatable {
    /// The turn being followed; nil before a turn starts and after it ended.
    private var turn: String?
    /// The wait that rang last, by command, so a wait rings once however often it is seen.
    private var wait: Wait?

    private struct Wait: Sendable, Equatable {
        var alert: TurnAlert
        var command: String
    }

    public init() {}

    /// A turn of this app started.
    public mutating func start(_ turn: String) {
        self.turn = turn
        wait = nil
    }

    /// The turn is running and waits for the user (`alert`, `.approval` or `.question`) on
    /// `command`, or does not wait (nil). A new wait rings; the same one seen again does not.
    public mutating func waiting(_ alert: TurnAlert?, command: String?) -> TurnAlert? {
        guard turn != nil else { return nil }
        guard let alert, !alert.ends, let command else {
            wait = nil
            return nil
        }
        let next = Wait(alert: alert, command: command)
        if next == wait { return nil }
        wait = next
        return alert
    }

    /// The turn ended. It rings once; a turn not started here, or ended already, is silent.
    public mutating func end(failed: Bool) -> TurnAlert? {
        guard turn != nil else { return nil }
        turn = nil
        wait = nil
        return failed ? .failed : .done
    }
}

/// How an alert shows while the app is on screen. Off screen the system shows it, with the
/// sound when `sound` is on.
public struct AlertPresentation: Sendable, Equatable {
    /// A banner and a place in Notification Center.
    public var banner: Bool
    public var sound: Bool

    public static let hidden = AlertPresentation(banner: false, sound: false)

    public init(banner: Bool, sound: Bool) {
        self.banner = banner
        self.sound = sound
    }

    /// On screen: the chat in front shows the alert itself, so only its sound plays; another
    /// chat's alert shows a banner too. `sound` is Settings › Notifications › Sound.
    public static func onScreen(sameChat: Bool, sound: Bool) -> AlertPresentation {
        AlertPresentation(banner: !sameChat, sound: sound)
    }

    /// Nothing would show or sound: the notification need not be posted.
    public var isHidden: Bool { !banner && !sound }
}
