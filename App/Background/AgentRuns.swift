import DuskCore
import Foundation
import Observation
import UIKit
import UserNotifications
#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

/// Display state of the running turn for the system. Neither the prompt nor tool I/O goes into it.
struct RunProgress: Sendable, Equatable {
    var id: String
    var step: Int64 = 0
    /// What the run waits for the user to do (`.approval` or `.question`); nil while it works.
    var waiting: TurnAlert?
}

/// Keeps a turn alive when the app leaves the screen and tells the user how it ended.
///
/// While a run works, a background task holds the process (`beginBackgroundTask`; on
/// iOS 26 also a `BGContinuedProcessingTask`, which shows the system's progress UI and
/// lasts longer). While it waits for the user the background task is let go, as Android
/// drops its wake lock. Off screen, local notifications say the step, that the run waits,
/// and how it ended; they carry only these phrases, never conversation text. Tapping one
/// opens the chat (`onOpen`); the Stop action stops the run.
///
/// The moments that need the user ring (`TurnAlerts`): the end once, each wait once, with
/// the sound only while Settings › Notifications › Sound is on. On screen they are posted
/// too, and `NotificationRelay` lets the chat in front only sound (`AlertPresentation`).
@MainActor @Observable
final class AgentRuns {
    private(set) var progress: RunProgress?
    /// The app is on screen. Set from the scene phase.
    @ObservationIgnored var visible = false {
        didSet { if visible { withdraw(Self.progressNotice) } }
    }
    /// Chat of the last run, for opening it from a notification.
    private(set) var lastChat: Int64?
    /// The chat on screen, for `NotificationRelay`.
    @ObservationIgnored private(set) var shownChat: Int64?
    /// Show the chat of the run; set by the owner (`ChatViewModel.openRun`).
    @ObservationIgnored var onOpen: (() -> Void)?
    /// A scheduled task's reminder was tapped (`run` false) or its Run action chosen.
    /// One that arrives before the owner is set waits for it.
    @ObservationIgnored var onSchedule: ((_ id: String, _ run: Bool) -> Void)? {
        didSet { if let waiting = scheduled { scheduled = nil; reminded(waiting.id, run: waiting.run) } }
    }
    @ObservationIgnored private var scheduled: (id: String, run: Bool)?
    @ObservationIgnored private var cancel: (() -> Void)?
    @ObservationIgnored private var warn: ((String) -> Void)?
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    /// The `BGContinuedProcessingTask` of the run, on iOS 26.
    @ObservationIgnored private var continued: AnyObject?
    /// Text of the last progress notification, so each is posted once.
    @ObservationIgnored private var shown: String?
    /// Progress updates seen, for the continued task's progress bar.
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private let relay = NotificationRelay()
    @ObservationIgnored private var alerts = TurnAlerts()
    /// Settings › Notifications › Sound, as the last state had it.
    @ObservationIgnored private var sound = true

    static let taskIdentifier = "dev.duskcode.ios.agent"
    static let category = "agent.run"
    static let stopAction = "agent.stop"
    private static let progressNotice = "agent.progress"
    private static let resultNotice = "agent.result"
    private static var registered = false

    init() {
        relay.runs = self
        UNUserNotificationCenter.current().delegate = relay
        registerCategory()
    }

    /// A turn is about to start. `stop` stops it; `warning` shows a string key to the user.
    func begin(stop: @escaping () -> Void, warning: @escaping (String) -> Void) {
        guard progress == nil else { return }
        lastChat = nil
        cancel = stop
        warn = warning
        let run = RunProgress(id: UUID().uuidString)
        progress = run
        alerts.start(run.id)
        shown = nil
        ticks = 0
        registerCategory()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        withdraw(Self.resultNotice)
        hold(run.id)
        startContinued()
        if background == .invalid, continued == nil { unavailable() }
    }

    /// Follow the state after every change.
    func reflect(_ state: Snapshot?, _ gate: CommandGate) {
        if let state {
            shownChat = state.active
            sound = state.settings.notificationSound
        }
        guard let run = progress else { return }
        guard let state, let generating = state.generating else {
            // A turn that never ran (refused at once) says so in its own error alert.
            let ended = lastChat == nil ? nil : alerts.end(failed: state == nil || state?.error != nil)
            finish()
            if let ended { deliver(ended, chat: lastChat) }
            return
        }
        lastChat = generating
        let command = state.command
        let waiting = Self.waiting(command, gate)
        let next = RunProgress(id: run.id, step: command?.step ?? run.step, waiting: waiting)
        if next != run { progress = next }
        ticks += 1
        follow(next)
        if let alert = alerts.waiting(waiting, command: command.map { String($0.id) }) {
            deliver(alert, chat: generating)
        }
    }

    /// What the command waits for the user to do: answer a pause, or approve it.
    private static func waiting(_ command: Command?, _ gate: CommandGate) -> TurnAlert? {
        guard gate.waiting(command) else { return nil }
        return gate.pause != nil ? .question : .approval
    }

    /// The system or the notification asked to stop run `id`.
    func stop(id: String?, timeout: Bool = false) {
        guard let id, progress?.id == id else { return }
        let stop = cancel
        if timeout { warn?("agent_timeout") }
        finish()
        stop?()
    }

    /// Background execution was refused.
    func unavailable() {
        warn?("agent_unavailable")
        finish()
    }

    func finish() {
        cancel = nil
        warn = nil
        progress = nil
        shown = nil
        release()
        completeContinued(success: true)
        withdraw(Self.progressNotice)
    }

    /// A notification was tapped.
    func open() { onOpen?() }

    /// A scheduled task's reminder was answered.
    func reminded(_ id: String, run: Bool) {
        guard let onSchedule else { return scheduled = (id, run) }
        onSchedule(id, run)
    }

    // MARK: Background time

    private func follow(_ run: RunProgress) {
        if run.waiting != nil { release() } else { hold(run.id) }
        let text = Self.describe(run)
        updateContinued(text)
        // A wait is an alert, posted by `deliver`.
        guard !visible, run.waiting == nil, text != shown else { return }
        shown = text
        // The system shows the continued task's progress itself.
        if continued != nil { return }
        UNUserNotificationCenter.current().add(Self.notification(text, run: run, sound: false))
    }

    private func hold(_ id: String) {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "Duskcode agent") { [weak self] in
            MainActor.assumeIsolated { self?.expired(id) }
        }
    }

    private func release() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// The system ends the background time: stop the run as Android's `onTimeout` does.
    private func expired(_ id: String) {
        release()
        // The continued task, where there is one, keeps the run going on its own.
        guard progress?.id == id, continued == nil else { return }
        if !visible { notify(uiString("agent_timeout", table: .background)) }
        stop(id: id, timeout: true)
    }

    private static func describe(_ run: RunProgress) -> String {
        if let waiting = run.waiting { return text(waiting) }
        if run.step == 0 { return uiString("agent_working", table: .background) }
        return uiString("agent_step", table: .background, run.step)
    }

    /// The words of an alert, the original's "Done", "Failed", "Waits for your approval"
    /// and "Asks you a question".
    static func text(_ alert: TurnAlert) -> String {
        let key = switch alert {
        case .done: "agent_done"
        case .failed: "agent_failed"
        case .approval: "agent_approval"
        case .question: "agent_question"
        }
        return uiString(key, table: .background)
    }

    // MARK: Continued processing (iOS 26)

    private func startContinued() {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *) else { return }
        if !Self.registered {
            Self.registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: .main) {
                [weak self] task in
                MainActor.assumeIsolated { self?.attach(task) }
            }
        }
        guard Self.registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.taskIdentifier,
                                                       title: uiString("agent_channel", table: .background),
                                                       subtitle: uiString("agent_working", table: .background))
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func attach(_ task: BGTask) {
        guard let task = task as? BGContinuedProcessingTask, let run = progress, continued == nil else {
            task.setTaskCompleted(success: true)
            return
        }
        continued = task
        task.progress.totalUnitCount = 1000
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.continuedExpired(run.id) }
        }
        follow(progress ?? run)
    }
    #endif

    private func continuedExpired(_ id: String) {
        completeContinued(success: false)
        guard progress?.id == id else { return }
        if !visible { notify(uiString("agent_timeout", table: .background)) }
        stop(id: id, timeout: true)
    }

    private func updateContinued(_ text: String) {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask else { return }
        // No total is known: approach the end without reaching it.
        let completed = Int64(1000 - 1000 / (1 + Double(ticks) / 40))
        if completed > task.progress.completedUnitCount { task.progress.completedUnitCount = min(999, completed) }
        task.updateTitle(uiString("agent_channel", table: .background), subtitle: text)
        #endif
    }

    private func completeContinued(success: Bool) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = task.progress.totalUnitCount
            task.setTaskCompleted(success: success)
        }
        #endif
        continued = nil
    }

    // MARK: Notifications

    private func registerCategory() {
        let stop = UNNotificationAction(identifier: Self.stopAction, title: uiString("stop", table: .common), options: [.destructive])
        let category = UNNotificationCategory(identifier: Self.category, actions: [stop], intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([category, ScheduleReminders.notificationCategory()])
    }

    /// Why a run stopped, only when the app is not on screen.
    private func notify(_ text: String) {
        guard !visible else { return }
        withdraw(Self.progressNotice)
        UNUserNotificationCenter.current().add(Self.notification(text, run: nil, sound: sound))
    }

    /// Tell the user about `alert` of the turn in `chat`: a wait replaces the progress notice
    /// and offers Stop, an end replaces it with the outcome. On screen the relay decides how
    /// it shows; one that would neither show nor sound is not posted.
    private func deliver(_ alert: TurnAlert, chat: Int64?) {
        let text = Self.text(alert)
        let run = alert.ends ? nil : progress
        if visible {
            if AlertPresentation.onScreen(sameChat: chat == shownChat, sound: sound).isHidden { return }
        } else if run != nil {
            shown = text
        } else {
            withdraw(Self.progressNotice)
        }
        UNUserNotificationCenter.current().add(Self.notification(text, run: run, sound: sound, alert: alert, chat: chat))
    }

    /// A notice of the run. Routine progress (no `alert`, a run that does not wait)
    /// replaces the previous notice silently; an alert, or how a run ended (no run), is
    /// active and sounds while `sound` is on.
    static func notification(_ text: String, run: RunProgress?, sound: Bool, alert: TurnAlert? = nil,
                             chat: Int64? = nil) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = uiString("agent_channel", table: .background)
        content.body = text
        content.threadIdentifier = "agent"
        let active = alert != nil || run == nil || run?.waiting != nil
        content.interruptionLevel = active ? .active : .passive
        if active, sound { content.sound = .default }
        var info: [String: Any] = [:]
        if let run {
            content.categoryIdentifier = Self.category
            info["run"] = run.id
        }
        if let alert { info[alertKey] = alert.rawValue }
        if let chat { info[chatKey] = chat }
        content.userInfo = info
        return UNNotificationRequest(identifier: run == nil ? resultNotice : progressNotice, content: content, trigger: nil)
    }

    /// The alert a notification carries, and the chat it is about.
    nonisolated static let alertKey = "alert"
    nonisolated static let chatKey = "chat"

    private func withdraw(_ identifier: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}
