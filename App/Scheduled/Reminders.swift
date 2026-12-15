// Local notifications at the due time of scheduled tasks (D23). iOS does not start the app
// at an exact time, so the reminder is the trigger: its Run action opens the app and runs
// the task. Which reminders to keep is the core's decision (`Timetable.reminders`).
import DuskCore
import Foundation
import UserNotifications

/// Keeps the pending reminders in step with the timetable: the nearest
/// `Timetable.reminderLimit` occurrences, under iOS's 64 pending notifications per app.
@MainActor
final class ScheduleReminders {
    static let shared = ScheduleReminders()

    nonisolated static let category = "schedule.due"
    nonisolated static let runAction = "schedule.run"
    /// The key of the schedule's id in a reminder's `userInfo`.
    nonisolated static let scheduleKey = "schedule"
    nonisolated private static let prefix = "schedule."

    /// What was planned last, so an unchanged timetable is not planned again.
    private var planned: [Reminder]?
    private var writing: Task<Void, Never>?

    /// The category with the Run action; `AgentRuns` registers it with its own.
    nonisolated static func notificationCategory() -> UNNotificationCategory {
        let run = UNNotificationAction(identifier: runAction, title: uiString("reminder_run", table: .scheduled),
                                       options: [.foreground])
        return UNNotificationCategory(identifier: category, actions: [run], intentIdentifiers: [])
    }

    /// Replace the pending reminders with those of `schedules` after now.
    func plan(_ schedules: [Schedule], now: Date = Date()) {
        let reminders = Timetable.reminders(schedules, after: now, calendar: .autoupdatingCurrent)
        guard reminders != planned else { return }
        planned = reminders
        let requests = reminders.compactMap { Self.request($0, now: now) }
        // One plan at a time: a plan that read the pending list before the last one wrote
        // would leave that one's reminders behind.
        let previous = writing
        writing = Task {
            await previous?.value
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for request in requests { try? await center.add(request) }
        }
    }

    /// Wait until the last plan is written.
    func written() async { await writing?.value }

    /// Forget what was planned, so the next `plan` writes the reminders again (after the
    /// system may have dropped them, as on a background refresh).
    func invalidate() { planned = nil }

    /// A reminder holds the task's own title and nothing from its prompt or chats: it shows
    /// on the lock screen.
    private static func request(_ reminder: Reminder, now: Date) -> UNNotificationRequest? {
        let delay = reminder.at.timeIntervalSince(now)
        guard delay >= 1 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = ScheduleWords.title(reminder.title)
        content.body = uiString("reminder_body", table: .scheduled)
        content.categoryIdentifier = category
        content.threadIdentifier = "schedule"
        content.interruptionLevel = .active
        content.sound = .default
        content.userInfo = [scheduleKey: reminder.schedule]
        // A real-time interval: the moment is already placed on the calendar, clock
        // changes included.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        let identifier = prefix + reminder.schedule + "." + String(reminder.at.milliseconds)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }
}
