// When scheduled tasks run (projects/core/src/project/schedule.rs): drafts are checked here
// and the next run is worked out on the device's calendar, clock changes included.
import Foundation

/// The rules of the timetable. Pure: the calendar (with its time zone) is passed in.
public enum Timetable {
    /// The most schedules, so nothing can fill the store with timers.
    public static let maxSchedules = 100
    /// The longest prompt, in characters; also the cap of a prompt from Shortcuts.
    public static let maxPromptCharacters = 20_000
    /// The longest title: it is what a reminder shows.
    public static let maxTitleCharacters = 80
    /// The shortest interval, so a mistake cannot start a model run every minute.
    public static let minIntervalMinutes = 5
    /// The longest interval: a week.
    public static let maxIntervalMinutes = 7 * 24 * 60
    /// Reminders planned at once. iOS keeps 64 pending notifications per app; the rest stay
    /// free for the agent's own notices (`AgentRuns`).
    public static let reminderLimit = 60
    /// Missed runs are counted up to this many.
    public static let missedCap = 99

    // MARK: Checks

    /// Refuses a draft that could not run or would run too often. `now` in Unix ms.
    public static func check(_ draft: ScheduleDraft, now: Int64) throws {
        try checkPrompt(draft.prompt)
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count <= maxTitleCharacters, !title.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { throw DuskError.invalidSchedule }
        switch draft.repeats {
        case let .once(at):
            guard at > now else { throw DuskError.schedulePast }
        case let .interval(minutes):
            guard (minIntervalMinutes...maxIntervalMinutes).contains(minutes) else { throw DuskError.scheduleInterval }
        case let .weekly(day, _):
            guard (0...6).contains(day) else { throw DuskError.invalidSchedule }
        case let .custom(days, _):
            guard days > 0, days <= Repeat.everyDay else { throw DuskError.invalidSchedule }
        default:
            break
        }
        if let (_, at) = draft.repeats.daysAndTime, !at.isValid { throw DuskError.invalidSchedule }
    }

    /// A prompt to send unattended: not blank, at most `maxPromptCharacters`.
    public static func checkPrompt(_ prompt: String) throws {
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, prompt.count <= maxPromptCharacters else { throw DuskError.invalidSchedule }
    }

    // MARK: Next run

    /// The first run after `now`, or nil for a single run whose time has passed.
    public static func next(_ repeats: Repeat, after now: Date, calendar: Calendar) -> Date? {
        switch repeats {
        case let .once(at):
            let date = Date(milliseconds: at)
            return date > now ? date : nil
        case let .interval(minutes):
            guard minutes > 0 else { return nil }
            return now.addingTimeInterval(TimeInterval(minutes) * 60)
        default:
            guard let (days, at) = repeats.daysAndTime else { return nil }
            return nextOnDays(days, at: at, after: now, calendar: calendar)
        }
    }

    /// The first chosen day, today included, whose time is still ahead. A time a clock
    /// change skips runs an hour later (02:30 becomes 03:30); a time it repeats runs at its
    /// first occurrence.
    static func nextOnDays(_ days: Int, at: Clock, after now: Date, calendar: Calendar) -> Date? {
        guard days & Repeat.everyDay != 0, at.isValid else { return nil }
        let today = calendar.startOfDay(for: now)
        // Eight days: today's time may have passed and the same weekday comes again.
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            guard days & weekdayBit(day, calendar) != 0 else { continue }
            var parts = calendar.dateComponents([.era, .year, .month, .day], from: day)
            parts.hour = at.hour
            parts.minute = at.minute
            guard let moment = calendar.date(from: parts), moment > now else { continue }
            return moment
        }
        return nil
    }

    /// Bit 0 for Monday to bit 6 for Sunday.
    static func weekdayBit(_ date: Date, _ calendar: Calendar) -> Int {
        // Calendar weekdays are 1 (Sunday) to 7 (Saturday).
        1 << ((calendar.component(.weekday, from: date) + 5) % 7)
    }

    /// How often `schedule` came due from its `next` up to `now`, at least 1 for a due one,
    /// at most `missedCap`; 0 when it is not due.
    public static func missed(_ schedule: Schedule, now: Date, calendar: Calendar) -> Int {
        guard let first = schedule.next, schedule.enabled, Date(milliseconds: first) <= now else { return 0 }
        var count = 1
        var moment = Date(milliseconds: first)
        while count < missedCap, let following = following(schedule.repeats, after: moment, calendar: calendar),
              following <= now {
            count += 1
            moment = following
        }
        return count
    }

    /// The occurrence after `moment` as the timetable would have planned it then; nil for a
    /// single run.
    private static func following(_ repeats: Repeat, after moment: Date, calendar: Calendar) -> Date? {
        if case .once = repeats { return nil }
        return next(repeats, after: moment, calendar: calendar)
    }

    // MARK: Reminders

    /// The reminders to plan: the nearest occurrences after `now` of every enabled schedule,
    /// soonest first, at most `limit`. A schedule on days gives several; an interval only its
    /// next run, since it counts from the run that has not happened yet. A schedule on days
    /// that is due and has not run yet (its reminder came already) goes on from its next day.
    public static func reminders(_ schedules: [Schedule], after now: Date, calendar: Calendar,
                                 limit: Int = reminderLimit) -> [Reminder] {
        var found: [Reminder] = []
        for schedule in schedules where schedule.enabled {
            guard var moment = schedule.next.map(Date.init(milliseconds:)) else { continue }
            if moment <= now {
                guard schedule.repeats.daysAndTime != nil,
                      let following = next(schedule.repeats, after: now, calendar: calendar) else { continue }
                moment = following
            }
            var occurrences = 0
            while occurrences < limit {
                found.append(Reminder(schedule: schedule.id, title: schedule.title, at: moment))
                occurrences += 1
                guard case .some = schedule.repeats.daysAndTime,
                      let following = following(schedule.repeats, after: moment, calendar: calendar) else { break }
                moment = following
            }
        }
        return Array(found.sorted { ($0.at, $0.schedule) < ($1.at, $1.schedule) }.prefix(max(0, limit)))
    }
}

extension Date {
    /// A moment in Unix milliseconds.
    public init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
    }

    /// Unix milliseconds, rounded.
    public var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}
