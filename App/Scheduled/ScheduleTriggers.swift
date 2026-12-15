// What starts or plans a scheduled task on iOS: the reminder's actions, catch-up when the
// app comes to the screen or a turn ends, and a background refresh that only plans the
// reminders again. Nothing here runs a task while the app is in the background.
import BackgroundTasks
import DuskCore
import SwiftUI

@MainActor
enum ScheduleTriggers {
    /// In `BGTaskSchedulerPermittedIdentifiers` (project.yml), with the `fetch` mode.
    static let refreshTask = "dev.duskcode.ios.reminders"

    /// At launch, before it ends: route reminder answers and Shortcuts to `vm` and register
    /// the background refresh.
    static func install(_ vm: ChatViewModel) {
        IntentBridge.model = vm
        vm.runs.onSchedule = { [weak vm] id, run in
            guard let vm else { return }
            // A tap on the reminder opens the app, and catch-up runs what is due.
            if run { vm.runSchedule(id) } else { vm.openRun() }
        }
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTask, using: .main) { [weak vm] task in
            MainActor.assumeIsolated { refresh(task, vm) }
        }
    }

    /// Ask iOS for a refresh in a few hours; it picks the time.
    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Plan the reminders from the stored timetable once the database is open.
    private static func refresh(_ task: BGTask, _ vm: ChatViewModel?) {
        scheduleRefresh()
        let work = Task { @MainActor in
            var tries = 0
            while vm?.state == nil, tries < 50 {
                tries += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let schedules = vm?.state.map({ $0.schedules ?? [] }) else { return false }
            ScheduleReminders.shared.invalidate()
            ScheduleReminders.shared.plan(schedules)
            await ScheduleReminders.shared.written()
            return true
        }
        task.expirationHandler = { work.cancel() }
        Task { @MainActor in task.setTaskCompleted(success: await work.value) }
    }
}

/// Follows the app's state for the timetable: reminders when the tasks change, catch-up
/// on screen, a refresh request when the app leaves.
struct ScheduleLifecycle: ViewModifier {
    let vm: ChatViewModel
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: vm.state?.schedules) { _, schedules in
                if vm.state != nil { ScheduleReminders.shared.plan(schedules ?? []) }
            }
            .onChange(of: vm.state != nil) { _, open in
                guard open else { return }
                ScheduleReminders.shared.plan(vm.state?.schedules ?? [])
                if phase == .active { vm.catchUp() }
            }
            .onChange(of: phase) { _, phase in
                if phase == .active, let s = vm.state {
                    // Reminders that fired meanwhile leave room for later ones.
                    ScheduleReminders.shared.plan(s.schedules ?? [])
                    vm.catchUp()
                }
                if phase == .background { ScheduleTriggers.scheduleRefresh() }
            }
            .onChange(of: vm.state?.generating == nil) { _, idle in
                if idle, phase == .active { vm.catchUp() }
            }
    }
}
