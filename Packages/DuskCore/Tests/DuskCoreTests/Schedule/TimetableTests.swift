// The timetable: when a task runs next, around clock changes too, and what a draft may be.
import Foundation
import Testing
@testable import DuskCore

private func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private let newYork = calendar("America/New_York")
private let utc = calendar("UTC")

private func at(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func local(_ date: Date?, _ calendar: Calendar) -> String {
    guard let date else { return "nil" }
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = calendar.timeZone
    return formatter.string(from: date)
}

private func clock(_ hour: Int, _ minute: Int = 0) -> Clock { Clock(hour: hour, minute: minute) }

// 2026-11-13 is a Friday.
@Test func aDailyRunIsTodayUntilItsTimeThenTomorrow() {
    let daily = Repeat.daily(at: clock(9, 30))
    #expect(Timetable.next(daily, after: at(utc, 2026, 11, 13, 8), calendar: utc) == at(utc, 2026, 11, 13, 9, 30))
    #expect(Timetable.next(daily, after: at(utc, 2026, 11, 13, 9, 30), calendar: utc) == at(utc, 2026, 11, 14, 9, 30))
}

@Test func weekendsSkipToSaturdayAndWeeklyComesBackInAWeek() {
    let weekends = Repeat.custom(days: Repeat.weekendBits, at: clock(10))
    #expect(Timetable.next(weekends, after: at(utc, 2026, 11, 13, 12), calendar: utc) == at(utc, 2026, 11, 14, 10))
    let friday = Repeat.weekly(day: 4, at: clock(7))
    #expect(Timetable.next(friday, after: at(utc, 2026, 11, 13, 7), calendar: utc) == at(utc, 2026, 11, 20, 7))
    let weekdays = Repeat.weekdays(at: clock(9))
    #expect(Timetable.next(weekdays, after: at(utc, 2026, 11, 13, 10), calendar: utc) == at(utc, 2026, 11, 16, 9))
}

@Test func aSingleRunInThePastNeverComes() {
    let past = at(utc, 2026, 11, 13, 6).milliseconds
    #expect(Timetable.next(.once(at: past), after: at(utc, 2026, 11, 13, 8), calendar: utc) == nil)
    let draft = ScheduleDraft(project: 1, prompt: "check", repeats: .once(at: past))
    #expect(throws: DuskError.schedulePast) { try Timetable.check(draft, now: at(utc, 2026, 11, 13, 8).milliseconds) }
}

// 2026-03-08 02:00 in New York springs forward to 03:00.
@Test func aTimeTheSpringChangeSkipsRunsAnHourLater() {
    let daily = Repeat.daily(at: clock(2, 30))
    let next = Timetable.next(daily, after: at(newYork, 2026, 3, 7, 12), calendar: newYork)
    #expect(local(next, newYork) == "2026-03-08T03:30:00-04:00")
    let skipped = Timetable.next(daily, after: at(newYork, 2026, 3, 8, 0), calendar: newYork)
    #expect(local(skipped, newYork) == "2026-03-08T03:30:00-04:00")
    let after = Timetable.next(daily, after: skipped!, calendar: newYork)
    #expect(local(after, newYork) == "2026-03-09T02:30:00-04:00")
}

@Test func aLocalTimeKeepsItsHourAcrossTheChange() {
    let daily = Repeat.daily(at: clock(9))
    let before = Timetable.next(daily, after: at(newYork, 2026, 3, 7, 10), calendar: newYork)
    #expect(local(before, newYork) == "2026-03-08T09:00:00-04:00")
    // Only 23 hours pass: the day is short.
    #expect(before!.timeIntervalSince(at(newYork, 2026, 3, 7, 9)) == 23 * 3600)
    let fall = Timetable.next(daily, after: at(newYork, 2026, 10, 31, 10), calendar: newYork)
    #expect(local(fall, newYork) == "2026-11-01T09:00:00-05:00")
}

// 2026-11-01 02:00 in New York falls back to 01:00: 01:30 comes twice.
@Test func aTimeTheAutumnChangeRepeatsRunsOnce() {
    let daily = Repeat.daily(at: clock(1, 30))
    let first = Timetable.next(daily, after: at(newYork, 2026, 11, 1, 0), calendar: newYork)
    #expect(local(first, newYork) == "2026-11-01T01:30:00-04:00")
    // Not again an hour later, at the repeated 01:30, but the next day.
    let second = Timetable.next(daily, after: first!, calendar: newYork)
    #expect(local(second, newYork) == "2026-11-02T01:30:00-05:00")
}

@Test func anIntervalCountsRealMinutesAcrossTheChange() {
    let start = at(newYork, 2026, 3, 8, 1, 30)
    let next = Timetable.next(.interval(minutes: 60), after: start, calendar: newYork)
    #expect(local(next, newYork) == "2026-03-08T03:30:00-04:00")
    #expect(next!.timeIntervalSince(start) == 3600)
}

@Test func missedRunsAreCountedAndCapped() {
    let calendar = utc
    let first = at(calendar, 2026, 11, 10, 9)
    var schedule = Schedule(id: "a", project: 1, prompt: "x", repeats: .daily(at: clock(9)), next: first.milliseconds)
    #expect(Timetable.missed(schedule, now: at(calendar, 2026, 11, 10, 8), calendar: calendar) == 0)
    #expect(Timetable.missed(schedule, now: at(calendar, 2026, 11, 10, 9), calendar: calendar) == 1)
    #expect(Timetable.missed(schedule, now: at(calendar, 2026, 11, 13, 12), calendar: calendar) == 4)
    schedule.repeats = .interval(minutes: 5)
    #expect(Timetable.missed(schedule, now: at(calendar, 2027, 1, 1, 0), calendar: calendar) == Timetable.missedCap)
    schedule.enabled = false
    #expect(Timetable.missed(schedule, now: at(calendar, 2026, 11, 13, 12), calendar: calendar) == 0)
}

@Test func remindersAreTheNearestOccurrencesUpToTheLimit() {
    let now = at(utc, 2026, 11, 13, 8)
    let daily = Schedule(id: "daily", project: 1, title: "Daily", prompt: "x", repeats: .daily(at: clock(9)),
                         next: at(utc, 2026, 11, 13, 9).milliseconds)
    let hourly = Schedule(id: "hourly", project: 1, prompt: "x", repeats: .interval(minutes: 60),
                          next: at(utc, 2026, 11, 13, 8, 30).milliseconds)
    let off = Schedule(id: "off", project: 1, prompt: "x", repeats: .daily(at: clock(8, 15)), enabled: false,
                       next: at(utc, 2026, 11, 13, 8, 15).milliseconds)
    let reminders = Timetable.reminders([daily, hourly, off], after: now, calendar: utc, limit: 3)
    #expect(reminders.map(\.schedule) == ["hourly", "daily", "daily"])
    #expect(reminders.map(\.at) == [at(utc, 2026, 11, 13, 8, 30), at(utc, 2026, 11, 13, 9), at(utc, 2026, 11, 14, 9)])
    #expect(reminders[1].title == "Daily")
    let many = (0..<100).map {
        Schedule(id: "s\($0)", project: 1, prompt: "x", repeats: .daily(at: clock(9)), next: at(utc, 2026, 11, 13, 9).milliseconds)
    }
    #expect(Timetable.reminders(many, after: now, calendar: utc).count == Timetable.reminderLimit)
    // Due and not run: a daily task goes on from tomorrow, a single run and an interval wait.
    let later = at(utc, 2026, 11, 13, 10)
    let once = Schedule(id: "once", project: 1, prompt: "x", repeats: .once(at: now.milliseconds), next: now.milliseconds)
    let due = Timetable.reminders([daily, hourly, once], after: later, calendar: utc, limit: 5)
    #expect(due.map(\.schedule) == ["daily", "daily", "daily", "daily", "daily"])
    #expect(due.first?.at == at(utc, 2026, 11, 14, 9))
}

@Test func draftsThatCannotRunOrRunTooOftenAreRefused() {
    let now = at(utc, 2026, 11, 13, 8).milliseconds
    func draft(_ repeats: Repeat, prompt: String = "check the build", title: String = "") -> ScheduleDraft {
        ScheduleDraft(project: 1, title: title, prompt: prompt, repeats: repeats)
    }
    let refused: [(ScheduleDraft, DuskError)] = [
        (draft(.interval(minutes: 4)), .scheduleInterval),
        (draft(.interval(minutes: Timetable.maxIntervalMinutes + 1)), .scheduleInterval),
        (draft(.custom(days: 0, at: clock(9))), .invalidSchedule),
        (draft(.custom(days: 0b1000_0000, at: clock(9))), .invalidSchedule),
        (draft(.weekly(day: 7, at: clock(9))), .invalidSchedule),
        (draft(.daily(at: clock(24))), .invalidSchedule),
        (draft(.daily(at: clock(9, 60))), .invalidSchedule),
        (draft(.daily(at: clock(9)), prompt: "  \n "), .invalidSchedule),
        (draft(.daily(at: clock(9)), prompt: String(repeating: "x", count: Timetable.maxPromptCharacters + 1)), .invalidSchedule),
        (draft(.daily(at: clock(9)), title: String(repeating: "t", count: Timetable.maxTitleCharacters + 1)), .invalidSchedule),
        (draft(.daily(at: clock(9)), title: "bad\u{7}title"), .invalidSchedule),
    ]
    for (draft, error) in refused {
        #expect(throws: error) { try Timetable.check(draft, now: now) }
    }
    #expect(throws: Never.self) { try Timetable.check(draft(.interval(minutes: 5)), now: now) }
    #expect(throws: Never.self) {
        try Timetable.check(draft(.daily(at: clock(9)), prompt: String(repeating: "x", count: Timetable.maxPromptCharacters)), now: now)
    }
}

@Test func clocksAreReadStrictly() {
    #expect(Clock.parse("9:30") == clock(9, 30))
    #expect(Clock.parse(" 09:05 ") == clock(9, 5))
    for text in ["", "9", "24:00", "9:60", "-1:00", "9:3a", "009:00", "٩:٣٠", "9:30:00"] {
        #expect(Clock.parse(text) == nil, "\(text)")
    }
    #expect(clock(7, 5).description == "07:05")
}

@Test func repeatsKeepTheirJSONShape() throws {
    let repeats: [Repeat] = [.once(at: 5), .interval(minutes: 30), .daily(at: clock(9)), .weekdays(at: clock(9)),
                             .weekends(at: clock(10)), .weekly(day: 4, at: clock(7)), .custom(days: 3, at: clock(8))]
    for repeated in repeats {
        let data = try JSONEncoder().encode(repeated)
        #expect(try JSONDecoder().decode(Repeat.self, from: data) == repeated)
    }
    #expect(String(decoding: try JSONEncoder().encode(Repeat.interval(minutes: 30)), as: UTF8.self) == #"{"interval":{"minutes":30}}"#)
}
