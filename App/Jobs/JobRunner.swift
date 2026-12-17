// The app's side of background jobs: a terminal call with `background=true` starts its command
// beside the turn, and the user can send the model's running command to the background (the
// original's "To background"). DuskCore's `JobBook` keeps the jobs, their limits and results;
// this only runs their commands in the shell and hands their output and end to the book.
import DuskCore
import Foundation

@MainActor
final class JobRunner {
    let book: JobBook
    private let terminal: Terminal

    init(book: JobBook, terminal: Terminal) {
        self.book = book
        self.terminal = terminal
    }

    /// Start background command `command` of `chat` (its name checked by the engine); what the
    /// model reads at once.
    func start(_ command: Command, chat: Int64) -> String {
        guard let folder = Terminal.enter(command.root) else {
            return "Error: " + uiString("project_unavailable", table: .diagnostics)
        }
        let request = ShellRequest(command: command.text, cwd: folder, timeout: command.timeout)
        let shell = terminal.shell
        do {
            let id = try book.start(chat: chat, name: command.name ?? "", command: command.text, call: command.id) { id in
                let line = try shell.background(request)
                return own(line, id: id)
            }
            return "background job started: job_id=\(id)"
        } catch {
            return "Error: " + Self.message(error)
        }
    }

    /// Whether the user can send `command`, the model's command running now in `chat`, to
    /// the background: within the limits a job has.
    func canAdopt(_ command: Command, chat: Int64) -> Bool {
        command.isTerminal && !command.background && command.text.utf8.count <= JobBook.maxCommandBytes
            && book.refusal(chat: chat) == nil
    }

    /// Send `command` to the background; what the model reads instead of its output. nil when
    /// it cannot go, or has just ended.
    func adopt(_ command: Command, chat: Int64) -> String? {
        guard canAdopt(command, chat: chat), let line = terminal.shell.detach() else { return nil }
        // The call's description names the job when it reads as one; else its command does.
        let name = command.description.flatMap { try? JobName.check($0) } ?? ""
        do {
            let id = try book.start(chat: chat, name: name, command: command.text, call: command.id) { id in
                own(line, id: id)
            }
            return "the user moved this command to the background: job_id=\(id); its result joins this agent when it ends"
        } catch {
            // Nobody may own a line the book refused.
            line.cancel()
            return "Error: " + Self.message(error)
        }
    }

    /// The book gets the line's output and end; it stops the line through the control.
    private nonisolated func own(_ line: any BackgroundLine, id: String) -> JobBook.Control {
        let book = book
        line.adopt(output: { book.feed(id, $0, stderr: $1) }, done: { book.finish(id, $0) })
        return JobBook.Control { line.cancel() }
    }

    private static func message(_ error: any Error) -> String {
        (error as? ToolFailure)?.message ?? error.localizedDescription
    }
}
