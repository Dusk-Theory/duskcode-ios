// The line that welcomes an empty chat: one of a pool of keys of the app's Chat strings, some
// for a part of the day and most for any hour, picked at random for each empty chat shown and
// never the same line twice in a row. Nothing about the pick is saved.
import Foundation

/// A part of the day, by the hour of the clock.
public enum DayPart: Sendable, Equatable {
    case morning, afternoon, evening, night

    /// The part `hour` (0 to 23) falls in; night runs from 22 to 4.
    public init(hour: Int) {
        switch hour {
        case 5...10: self = .morning
        case 11...16: self = .afternoon
        case 17...21: self = .evening
        default: self = .night
        }
    }
}

/// One line of the pool.
public struct Greeting: Sendable, Equatable {
    /// The key in the app's Chat strings.
    public let key: String
    /// The part of the day the line speaks of; nil for a line that suits any hour.
    public let part: DayPart?

    /// Every line. The part-of-day ones come first; the rest suit any hour, so at least nine
    /// lines are eligible whenever the chat is opened.
    public static let pool: [Greeting] = [
        Greeting(key: "greeting_morning", part: .morning),
        Greeting(key: "greeting_coffee", part: .morning),
        Greeting(key: "greeting_afternoon", part: .afternoon),
        Greeting(key: "greeting_evening", part: .evening),
        Greeting(key: "greeting_dinner", part: .evening),
        Greeting(key: "greeting_night", part: .night),
        Greeting(key: "greeting_city", part: .night),
        Greeting(key: "greeting_bug", part: nil),
        Greeting(key: "greeting_diff", part: nil),
        Greeting(key: "greeting_idea", part: nil),
        Greeting(key: "greeting_compiler", part: nil),
        Greeting(key: "greeting_whiteboard", part: nil),
        Greeting(key: "greeting_sketch", part: nil),
        Greeting(key: "greeting_plan", part: nil),
        Greeting(key: "greeting_file", part: nil),
    ]

    /// The lines that may be shown at `hour`: those of its part of the day and the timeless.
    public static func eligible(hour: Int) -> [Greeting] {
        let now = DayPart(hour: hour)
        return pool.filter { $0.part == nil || $0.part == now }
    }

    /// A random eligible line at `hour`, other than the one whose key is `previous`.
    public static func pick(hour: Int, after previous: String?,
                            using generator: inout some RandomNumberGenerator) -> Greeting {
        let lines = eligible(hour: hour)
        let fresh = lines.filter { $0.key != previous }
        return (fresh.isEmpty ? lines : fresh).randomElement(using: &generator) ?? pool[0]
    }
}

/// The greeting of the chat on screen: the same line while that chat is shown, a new one,
/// never the last again, when another empty chat comes.
public struct GreetingPicker: Sendable {
    private var chat: Int64?
    private var key: String?

    public init() {}

    /// The key of the greeting for `chat`, picked at `hour` if `chat` is not the chat of the
    /// last pick.
    public mutating func key(for chat: Int64, hour: Int,
                             using generator: inout some RandomNumberGenerator) -> String {
        if chat == self.chat, let key { return key }
        let picked = Greeting.pick(hour: hour, after: key, using: &generator).key
        self.chat = chat
        key = picked
        return picked
    }

    /// `key(for:hour:using:)` with the system's random numbers.
    public mutating func key(for chat: Int64, hour: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return key(for: chat, hour: hour, using: &generator)
    }
}
