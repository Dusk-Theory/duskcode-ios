// How scheduled tasks read on screen and in reminders: repeat kinds, day names, intervals
// and moments, in the app's language.
import DuskCore
import Foundation

/// How a task repeats, without its times: what the editor chooses first.
enum RepeatKind: String, CaseIterable, Identifiable {
    case once, interval, daily, weekdays, weekends, weekly, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .once: uiString("repeat_once", table: .scheduled)
        case .interval: uiString("repeat_interval", table: .scheduled)
        case .daily: uiString("repeat_daily", table: .scheduled)
        case .weekdays: uiString("repeat_weekdays", table: .scheduled)
        case .weekends: uiString("repeat_weekends", table: .scheduled)
        case .weekly: uiString("repeat_weekly", table: .scheduled)
        case .custom: uiString("repeat_custom", table: .scheduled)
        }
    }

    init(_ repeats: Repeat) {
        switch repeats {
        case .once: self = .once
        case .interval: self = .interval
        case .daily: self = .daily
        case .weekdays: self = .weekdays
        case .weekends: self = .weekends
        case .weekly: self = .weekly
        case .custom: self = .custom
        }
    }
}

enum ScheduleWords {
    /// The intervals the editor offers, in minutes: 5 minutes to a week.
    static let intervals = [5, 15, 30, 60, 120, 240, 360, 720, 1440, 10080]

    /// "15 min", "2 h", "1 d".
    static func interval(_ minutes: Int) -> String {
        if minutes % 1440 == 0 { return uiString("interval_days", table: .scheduled, minutes / 1440) }
        if minutes % 60 == 0 { return uiString("interval_hours", table: .scheduled, minutes / 60) }
        return uiString("interval_minutes", table: .scheduled, minutes)
    }

    /// Short day names, Monday first, as the day bits count them.
    static var dayNames: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.shared.locale
        let sundayFirst = calendar.shortWeekdaySymbols
        return (0..<7).map { sundayFirst[($0 + 1) % 7] }
    }

    /// How a task repeats, in a few words.
    static func describe(_ repeats: Repeat) -> String {
        switch repeats {
        case let .once(at): return uiString("describe_once", table: .scheduled, moment(at))
        case let .interval(minutes): return uiString("describe_interval", table: .scheduled, interval(minutes))
        case let .daily(at): return uiString("describe_daily", table: .scheduled, at.description)
        case let .weekdays(at): return uiString("describe_weekdays", table: .scheduled, at.description)
        case let .weekends(at): return uiString("describe_weekends", table: .scheduled, at.description)
        case .weekly, .custom:
            guard let (bits, at) = repeats.daysAndTime else { return "" }
            let names = dayNames.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element)
            return uiString("describe_days", table: .scheduled, names.joined(separator: ", "), at.description)
        }
    }

    /// A moment in Unix milliseconds: "Today, 09:00", "15 Dec 2026, 09:00".
    static func moment(_ milliseconds: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.shared.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: Date(milliseconds: milliseconds))
    }

    /// What a reminder or a row calls the task: its title, else a plain name. Never the
    /// prompt: reminders show on the lock screen.
    static func title(_ title: String) -> String {
        title.isEmpty ? uiString("untitled_task", table: .scheduled) : title
    }

    /// The row's second line: how it repeats, where, and when it comes next.
    static func summary(_ schedule: Schedule, project: String?) -> String {
        var parts = [describe(schedule.repeats)]
        if let project { parts.append(project) }
        let next = schedule.next.map { uiString("next_reminder", table: .scheduled, moment($0)) }
            ?? uiString("no_next", table: .scheduled)
        return parts.joined(separator: " · ") + "\n" + next
    }
}
