// Background jobs from the views: Stop in the side panel, and To background on the model's
// running command.
import DuskCore
import Foundation

extension JobBook {
    /// The app's jobs, kept in Application Support so a restart can tell the agent which
    /// were cut off.
    static let app = JobBook(file: URL.applicationSupportDirectory.appending(path: "jobs.json"))
}

extension ChatViewModel {
    /// Stop a job of the active chat; its agent is told it was cancelled.
    func cancelJob(_ id: String) {
        execute(.cancelJob(id: id))
    }

    /// Whether `command`, the model's command running now, can go to the background.
    func canSendToBackground(_ command: Command) -> Bool {
        guard let state, let chat = state.generating, console.runningTool, console.reviewed?.id != command.id,
              state.command?.id == command.id else { return false }
        return jobs.canAdopt(command, chat: chat)
    }

    /// Send the model's running command to the background: the turn goes on, and the
    /// command's result joins it when it ends.
    func sendToBackground(_ command: Command) {
        guard canSendToBackground(command), let chat = state?.generating,
              let output = jobs.adopt(command, chat: chat) else { return }
        commands.adopt(ToolResult(id: command.id, output: output, report: Report(code: output.hasPrefix("Error: ") ? 1 : 0)))
        reevaluate()
    }
}
