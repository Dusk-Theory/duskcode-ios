// Scheduled tasks from the view model's side: catch-up while the app is on screen, a run
// from a reminder, and Shortcuts' Ask Duskcode. The engine decides; this only asks.
import DuskCore
import Foundation

extension ChatViewModel {
    /// Start the due tasks, one at a time: called when the app comes to the screen and
    /// again whenever a turn ends. Waits for a provider, so a launch that is still
    /// connecting does not use up the runs.
    func catchUp(now: Date = Date()) {
        guard let s = state, s.remote, s.generating == nil,
              s.schedules?.contains(where: { $0.isDue(now.milliseconds) }) == true else { return }
        execute(.runDue)
    }

    /// Run a task now and show its chat (a reminder's Run action, Shortcuts).
    func runSchedule(_ id: String) {
        execute(.runSchedule(id: id)) { [weak self] in self?.openRun() }
    }

    /// Shortcuts: send `text` unattended in a new chat of `project` and show it.
    func ask(project: Int64, text: String) {
        execute(.ask(project: project, text: text)) { [weak self] in self?.openRun() }
    }
}
