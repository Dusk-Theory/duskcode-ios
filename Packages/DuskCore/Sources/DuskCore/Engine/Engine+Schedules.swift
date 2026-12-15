// Scheduled tasks (projects/core/src/client/serve/chat/schedules.rs): the requests that keep
// the timetable and the runs it starts. A run sends the task's prompt to its chat, or to a
// new chat in its project, as an unattended turn: nothing that needs the user's yes runs
// (D23). iOS never wakes the app at the due time, so runs start from a reminder, from
// Shortcuts or when the app comes back (`runDue`).
import Foundation

extension Engine {
    func saveSchedule(_ draft: ScheduleDraft, _ store: any ChatStore) throws {
        let now = stamp
        try Timetable.check(draft, now: now)
        try checkTarget(project: draft.project, chat: draft.chat, store)
        let existing = try store.schedules()
        let old: Schedule?
        if let id = draft.id {
            guard let found = existing.first(where: { $0.id == id }) else { throw DuskError.stale }
            old = found
        } else {
            guard existing.count < Timetable.maxSchedules else { throw DuskError.tooManySchedules }
            old = nil
        }
        let next = draft.enabled
            ? Timetable.next(draft.repeats, after: Date(milliseconds: now), calendar: dependencies.calendar)?.milliseconds
            : nil
        let schedule = Schedule(id: draft.id ?? UUID().uuidString, project: draft.project, chat: draft.chat,
                                title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                                prompt: draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                                repeats: draft.repeats, enabled: draft.enabled, next: next, last: old?.last,
                                lastChat: old?.lastChat)
        try store.saveSchedule(schedule, created: now)
    }

    /// Run a task now and select its chat. A due task moves on to its next time.
    func runSchedule(_ id: String, _ store: any ChatStore) throws {
        guard turn == nil else { throw DuskError.busy }
        guard let schedule = try store.schedules().first(where: { $0.id == id }) else { throw DuskError.stale }
        let now = stamp
        let chat = try start(schedule, select: true, store)
        let due = schedule.isDue(now)
        try store.saveSchedule(advanced(schedule, now: now, ran: chat, moveOn: due), created: nil)
    }

    /// Start the earliest due task that can start, without changing the selected chat.
    /// Tasks that cannot start are reported in `away` and move on, so they are not tried at
    /// every launch; the rest wait while a turn runs.
    func runDue(_ store: any ChatStore) throws {
        guard turn == nil else { return }
        let now = stamp
        let due = try store.schedules().filter { $0.isDue(now) }.sorted { ($0.next ?? 0) < ($1.next ?? 0) }
        for schedule in due {
            var report = AwayRun(id: schedule.id, title: schedule.title, due: schedule.next ?? now,
                                 missed: max(1, Timetable.missed(schedule, now: Date(milliseconds: now),
                                                                 calendar: dependencies.calendar)))
            var chat: Int64?
            do {
                chat = try start(schedule, select: false, store)
                report.chat = chat
            } catch {
                report.error = (error as? DuskError)?.code ?? DuskError.unavailable.code
            }
            try store.saveSchedule(advanced(schedule, now: now, ran: chat, moveOn: true), created: nil)
            remember(report)
            if chat != nil { return }
        }
    }

    /// Shortcuts' Ask Duskcode: `text` in a new chat of `project`, unattended, selected.
    func ask(project: Int64, text: String, _ store: any ChatStore) throws {
        guard turn == nil else { throw DuskError.busy }
        try Timetable.checkPrompt(text)
        try checkTarget(project: project, chat: nil, store)
        try checkProvider(store)
        let chat = try store.newChat(project: project, created: stamp)
        try send(chat: chat, text: text.trimmingCharacters(in: .whitespacesAndNewlines), settings: try store.settings(),
                 unattended: true, store)
    }

    // MARK: Helpers

    /// The task's chat, or a new one in its project, sent the prompt unattended. Returns
    /// the chat; `select` false leaves the selected chat as it was.
    private func start(_ schedule: Schedule, select: Bool, _ store: any ChatStore) throws -> Int64 {
        let saved = try store.list().map(\.id)
        let target = schedule.chat.flatMap { saved.contains($0) ? $0 : nil }
        try checkTarget(project: schedule.project, chat: target, store)
        try checkProvider(store)
        let previous = try store.active()
        let chat: Int64
        if let target {
            chat = target
        } else {
            chat = try store.newChat(project: schedule.project, created: stamp)
            if !schedule.title.isEmpty { try store.rename(chat, title: schedule.title) }
            if !select { try store.select(previous) }
        }
        try send(chat: chat, text: schedule.prompt, settings: try store.settings(), unattended: true, store)
        if select { try store.select(chat) }
        return chat
    }

    /// A run needs a saved project (D23); a chat, when named, must be a saved chat in it.
    private func checkTarget(project: Int64, chat: Int64?, _ store: any ChatStore) throws {
        guard try store.projects().contains(where: { $0.id == project }) else { throw DuskError.projectRequired }
        guard let chat else { return }
        guard chat > 0, try store.list().contains(where: { $0.id == chat }), try store.projectID(chat: chat) == project
        else { throw DuskError.projectRequired }
    }

    /// Checked before a chat is made, so a run without a provider leaves no empty chat.
    private func checkProvider(_ store: any ChatStore) throws {
        guard remote, !(try store.settings().endpoint.isEmpty) else { throw DuskError.noProvider }
    }

    /// The task after a run (`ran` its chat, nil when it did not start). `moveOn` works out
    /// its next time from now, so one run makes up for every missed one; a single run that
    /// will not come again is switched off.
    private func advanced(_ schedule: Schedule, now: Int64, ran chat: Int64?, moveOn: Bool) -> Schedule {
        var next = schedule
        if let chat {
            next.last = now
            next.lastChat = chat
        }
        guard moveOn else { return next }
        next.next = Timetable.next(schedule.repeats, after: Date(milliseconds: now), calendar: dependencies.calendar)?
            .milliseconds
        if next.next == nil { next.enabled = false }
        return next
    }

    /// Keep one entry per task, the newest, and at most `Timetable.maxSchedules`.
    private func remember(_ report: AwayRun) {
        away.removeAll { $0.id == report.id }
        away.append(report)
        if away.count > Timetable.maxSchedules { away.removeFirst(away.count - Timetable.maxSchedules) }
    }
}
