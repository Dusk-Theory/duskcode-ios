// Background jobs and the turns, as the original's job manager and mailboxes: a terminal
// call with `background=true` is checked before it shows (name, size, limits); the message a
// finished job leaves joins the running turn of its chat after the round of tool calls it
// ends in (`inbox`), never in the middle of a call; a chat with no turn gets one of its own
// once nothing else runs (`deliverJobs`). A stopped turn leaves its jobs running.
import Foundation

extension Engine {
    /// The checked name of background command `command` of `chat`. Throws `ToolFailure` with
    /// the words for the model.
    func backgroundName(_ command: Command, chat: Int64) throws -> String {
        guard let name = command.name else { throw ToolFailure(JobName.required) }
        let checked = try JobName.check(name)
        guard command.text.utf8.count <= JobBook.maxCommandBytes else {
            throw ToolFailure("background command exceeds 16 KiB")
        }
        if let refusal = dependencies.jobs.refusal(chat: chat) { throw ToolFailure(refusal) }
        return checked
    }

    /// A round of tool calls of turn `serial` ended: the messages of its chat's finished jobs
    /// join the turn there, and the transcript.
    func inbox(turn serial: UInt64) -> [String] {
        guard var turn, turn.serial == serial, let store else { return [] }
        let messages = dependencies.jobs.take(chat: turn.chat)
        guard !messages.isEmpty else { return [] }
        for content in messages {
            try? store.append(chat: turn.chat, role: Message.job, content: content, detail: "", elapsed: nil, created: stamp)
            turn.live += dependencies.tokens.count(content)
        }
        self.turn = turn
        if !subscribers.isEmpty, let snapshot = try? snapshot(store, error: nil) { broadcast(.snapshot(snapshot)) }
        return messages
    }

    /// A job started or ended: an idle engine hands out what finished, and the screen learns
    /// it either way.
    func jobsChanged() {
        deliverJobs()
        guard !subscribers.isEmpty, let store, let snapshot = try? snapshot(store, error: unreported) else { return }
        unreported = nil
        broadcast(.snapshot(snapshot))
    }

    /// Nothing runs: the first chat with messages of finished jobs gets them, and a turn that
    /// reads them. A chat that is gone loses them. A turn that cannot start (no provider, a
    /// full context) leaves the messages in the transcript and says why.
    func deliverJobs() {
        guard turn == nil, remote, let store else { return }
        let jobs = dependencies.jobs
        for chat in jobs.waiting where turn == nil {
            let messages = jobs.take(chat: chat)
            guard (try? store.list())?.contains(where: { $0.id == chat }) == true else { continue }
            do {
                for content in messages {
                    try store.append(chat: chat, role: Message.job, content: content, detail: "", elapsed: nil, created: stamp)
                }
                try resend(chat: chat, images: true, settings: try store.settings(), store)
            } catch {
                report(error, request: "jobs")
                unreported = (error as? DuskError)?.code ?? error.localizedDescription
            }
        }
    }

    /// The background jobs, for the app that runs their commands.
    public nonisolated var jobs: JobBook { dependencies.jobs }

    /// What job `id` of `chat` printed: live while it runs, its result after; nil for a job
    /// the chat does not have.
    public nonisolated func jobOutput(chat: Int64, id: String) -> String? {
        try? dependencies.jobs.printed(chat: chat, id: id)
    }
}
