// Scheduled tasks (projects/protocol/src/project/schedule.rs): a prompt the engine sends, on
// a timetable, to a chat of a project. On iOS nothing runs at an exact time while the app is
// closed: the app reminds at the due time and the run starts when the user taps the reminder
// or opens the app (decision D23). When it runs next is `Timetable`'s decision.
import Foundation

/// A time of day on the device's clock.
public struct Clock: Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    /// Reads `9:30` or `09:30`.
    public static func parse(_ text: String) -> Clock? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy(\.isASCII) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        let clock = Clock(hour: hour, minute: minute)
        return clock.isValid ? clock : nil
    }

    public var isValid: Bool { (0..<24).contains(hour) && (0..<60).contains(minute) }

    public var description: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (a: Clock, b: Clock) -> Bool { (a.hour, a.minute) < (b.hour, b.minute) }
}

/// When a schedule runs. Days are a bit set: bit 0 for Monday to bit 6 for Sunday.
public enum Repeat: Codable, Sendable, Hashable {
    /// One run, at a moment in Unix milliseconds.
    case once(at: Int64)
    /// Every so many minutes, counted from the last run.
    case interval(minutes: Int)
    case daily(at: Clock)
    /// Monday to Friday.
    case weekdays(at: Clock)
    /// Saturday and Sunday.
    case weekends(at: Clock)
    /// One day a week, 0 for Monday.
    case weekly(day: Int, at: Clock)
    /// The chosen days.
    case custom(days: Int, at: Clock)

    public static let weekdayBits = 0b001_1111
    public static let weekendBits = 0b110_0000
    public static let everyDay = 0b111_1111

    /// The days it runs on and the time, or nil for one not tied to days.
    public var daysAndTime: (days: Int, at: Clock)? {
        switch self {
        case .once, .interval: nil
        case let .daily(at): (Self.everyDay, at)
        case let .weekdays(at): (Self.weekdayBits, at)
        case let .weekends(at): (Self.weekendBits, at)
        case let .weekly(day, at): (0...6).contains(day) ? (1 << day, at) : nil
        case let .custom(days, at): (days, at)
        }
    }
}

/// A scheduled task as stored. `chat` nil starts a new chat in the project at every run.
public struct Schedule: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Required (D23): a task runs only in a folder the user saved as a project.
    public var project: Int64
    /// The saved chat every run continues; nil for a new chat each time.
    public var chat: Int64?
    /// What reminders show; may be empty. The prompt never leaves the app in a reminder.
    public var title: String
    public var prompt: String
    public var repeats: Repeat
    public var enabled: Bool
    /// Unix milliseconds of the next run; nil once it will not run again.
    public var next: Int64?
    public var last: Int64?
    /// The chat its last run went to.
    public var lastChat: Int64?

    public init(id: String, project: Int64, chat: Int64? = nil, title: String = "", prompt: String,
                repeats: Repeat, enabled: Bool = true, next: Int64? = nil, last: Int64? = nil, lastChat: Int64? = nil) {
        self.id = id
        self.project = project
        self.chat = chat
        self.title = title
        self.prompt = prompt
        self.repeats = repeats
        self.enabled = enabled
        self.next = next
        self.last = last
        self.lastChat = lastChat
    }

    /// Due at `now` (Unix milliseconds).
    public func isDue(_ now: Int64) -> Bool {
        enabled && next.map { $0 <= now } == true
    }
}

/// What the app sends to make or change a schedule; the engine works out when it runs.
public struct ScheduleDraft: Codable, Sendable, Equatable {
    /// nil makes a new one.
    public var id: String?
    public var project: Int64
    public var chat: Int64?
    public var title: String
    public var prompt: String
    public var repeats: Repeat
    public var enabled: Bool

    public init(id: String? = nil, project: Int64, chat: Int64? = nil, title: String = "", prompt: String,
                repeats: Repeat, enabled: Bool = true) {
        self.id = id
        self.project = project
        self.chat = chat
        self.title = title
        self.prompt = prompt
        self.repeats = repeats
        self.enabled = enabled
    }
}

/// A schedule that came due while the app was away, for the "While you were away" card.
/// Holds the schedule's own title, never chat text.
public struct AwayRun: Codable, Sendable, Equatable, Identifiable {
    /// The schedule's id.
    public var id: String
    public var title: String
    /// Unix milliseconds of the first run it missed.
    public var due: Int64
    /// How many times it came due before it ran (at least 1; capped by `Timetable`).
    public var missed: Int
    /// The chat the run started in; nil when it did not start.
    public var chat: Int64?
    /// Why it did not start: a "dusk." code.
    public var error: String?

    public init(id: String, title: String, due: Int64, missed: Int, chat: Int64? = nil, error: String? = nil) {
        self.id = id
        self.title = title
        self.due = due
        self.missed = missed
        self.chat = chat
        self.error = error
    }
}

/// One reminder the app plans: the schedule and when it comes due.
public struct Reminder: Sendable, Equatable {
    public var schedule: String
    public var title: String
    public var at: Date

    public init(schedule: String, title: String, at: Date) {
        self.schedule = schedule
        self.title = title
        self.at = at
    }
}
