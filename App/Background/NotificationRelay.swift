// The delegate of the notification center: taps, the Stop action, scheduled reminders,
// and how an alert shows while the app is on screen.
import DuskCore
import Foundation
import UserNotifications

/// Receives notification taps and the Stop action for `AgentRuns`.
final class NotificationRelay: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    @MainActor weak var runs: AgentRuns?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let content = notification.request.content
        // A scheduled task's reminder shows, as its Run action is the way to start it.
        if content.userInfo[ScheduleReminders.scheduleKey] is String { return completionHandler([.banner, .list, .sound]) }
        // On screen the chat itself shows the run's progress; only alerts show.
        guard content.userInfo[AgentRuns.alertKey] is String else { return completionHandler([]) }
        let chat = content.userInfo[AgentRuns.chatKey] as? Int64
        let sound = content.sound != nil
        let complete = UncheckedPresenter(completionHandler)
        Task { @MainActor in
            let sameChat = chat != nil && chat == self.runs?.shownChat
            complete.call(Self.options(.onScreen(sameChat: sameChat, sound: sound)))
        }
    }

    /// The system's options for an alert shown on screen.
    static func options(_ presentation: AlertPresentation) -> UNNotificationPresentationOptions {
        var options: UNNotificationPresentationOptions = []
        if presentation.banner { options.formUnion([.banner, .list]) }
        if presentation.sound { options.insert(.sound) }
        return options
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

private struct UncheckedPresenter: @unchecked Sendable {
    let call: (UNNotificationPresentationOptions) -> Void
    init(_ call: @escaping (UNNotificationPresentationOptions) -> Void) { self.call = call }
}
