// The delegate of the notification center: taps, the Stop action and scheduled reminders.
import Foundation
import UserNotifications

/// Receives notification taps and the Stop action for `AgentRuns`.
final class NotificationRelay: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    @MainActor weak var runs: AgentRuns?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // On screen the chat itself shows the state; a scheduled task's reminder still
        // shows, as its Run action is the way to start it.
        let reminder = notification.request.content.userInfo[ScheduleReminders.scheduleKey] is String
        completionHandler(reminder ? [.banner, .list, .sound] : [])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let run = response.notification.request.content.userInfo["run"] as? String
        let schedule = response.notification.request.content.userInfo[ScheduleReminders.scheduleKey] as? String
        let complete = UncheckedHandler(completionHandler)
        Task { @MainActor in
            if let schedule {
                if action == ScheduleReminders.runAction || action == UNNotificationDefaultActionIdentifier {
                    self.runs?.reminded(schedule, run: action == ScheduleReminders.runAction)
                }
            } else if action == AgentRuns.stopAction {
                self.runs?.stop(id: run)
            } else if action == UNNotificationDefaultActionIdentifier {
                self.runs?.open()
            }
            complete.call()
        }
    }
}

private struct UncheckedHandler: @unchecked Sendable {
    let call: () -> Void
    init(_ call: @escaping () -> Void) { self.call = call }
}
