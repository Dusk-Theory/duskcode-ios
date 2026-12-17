// The requests that change state (`App::run`) and the snapshot they return.
import Foundation

extension Engine {
    func apply(_ request: Request, _ store: ChatRouter) throws {
        let id = try store.active()
        switch request {
        case .open, .refresh, .poll:
            break
        // The running turn keeps the folder it started in: only its own chat may not move.
        case let .saveProject(chat, project):
            guard project.id != 0 || turn?.chat != chat else { throw DuskError.busy }
            try store.saveProject(chat: chat, project: project)
        case let .attach(chat, project):
            guard turn?.chat != chat else { throw DuskError.busy }
            try store.attach(chat: chat, project: project)
        case let .forgetProject(project):
            if let turn, try store.projectID(chat: turn.chat) == project { throw DuskError.busy }
            try store.forgetProject(project)
        case let .createProject(project):
            try store.createProject(project, created: stamp)
        case let .start(project, temporary):
            try start(project: project, temporary: temporary, store)
        case let .context(chat, policy):
            guard chat == id else { throw DuskError.stale }
            try policy.validate()
            try store.setPolicy(chat: chat, policy: policy)
        case .summarize, .diff, .estimate, .markdown, .count, .models:
            throw DuskError.unavailable
        case let .zoom(percent):
            var settings = try store.settings()
            settings.zoom = percent
            try settings.validate(remote: remote)
            try store.configure(settings)
        case let .theme(theme, mode):
            var settings = try store.settings()
            settings.theme = ThemeCatalog.find(theme).id
            settings.themeMode = ThemeCatalog.modes.contains(mode) ? mode : "system"
            try store.configure(settings)
        case let .catalogLimit(endpoint, model, limit):
            var settings = try store.settings()
            if remote, settings.endpoint == endpoint, settings.remoteModel == model,
               settings.limitSource != "server", limit > 0 {
                settings.autoLimit = limit
                settings.limitSource = "catalog"
                try store.configure(settings)
            }
        case let .toolResult(result):
            _ = try answer(result, store)
        case let .approveTool(id):
            try approve(id)
        case let .pin(chat, message, pinned):
            guard chat == id else { throw DuskError.stale }
            try store.pin(chat: chat, message: message, pinned: pinned)
        case let .fork(chat, message, title):
            guard chat == id else { throw DuskError.stale }
            try store.fork(chat: chat, through: message, title: title, created: stamp)
        case .new:
            if try id < 0 || !store.history(id).isEmpty {
                try store.newChat(project: store.projectID(chat: id), created: stamp)
            }
        case let .select(chat):
            try store.select(chat)
        case let .rename(text):
            try store.rename(id, title: text)
        case let .renameChat(chat, text):
            try store.rename(chat, title: text)
        case .delete:
            try deleteChat(id, store)
        case let .deleteChat(chat):
            try deleteChat(chat, store)
        case let .pinChat(chat, pinned):
            try store.pinChat(chat, pinned: pinned)
        case let .configure(settings, remote, key):
            try configure(settings, remote: remote, key: key, store)
        case let .send(text):
            try send(chat: id, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                     settings: try store.settings(), store)
        case let .sendAttached(text, attachments):
            try send(chat: id, text: text.trimmingCharacters(in: .whitespacesAndNewlines), attachments: attachments,
                     settings: try store.settings(), store)
        case let .sendNow(text, attachments):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Nothing to send stops nothing.
            guard !text.isEmpty || !attachments.isEmpty else { throw DuskError.emptyMessage }
            try stop(store, agents: false)
            try send(chat: id, text: text, attachments: attachments, settings: try store.settings(), store)
        case let .resend(images):
            try resend(chat: id, images: images, settings: try store.settings(), store)
        case .stop:
            try stop(store)
        case let .saveProvider(profile, key):
            try saveProvider(profile, key: key, store)
        case let .selectProvider(provider):
            try selectProvider(provider, store)
        case let .forgetProvider(provider):
            try forgetProvider(provider, store)
        case let .unlock(endpoint, key):
            try unlock(endpoint: endpoint, key: key, store)
        case let .saveSchedule(draft):
            try saveSchedule(draft, store)
        case let .deleteSchedule(schedule):
            try store.deleteSchedule(schedule)
        case let .runSchedule(schedule):
            try runSchedule(schedule, store)
        case .runDue:
            try runDue(store)
        case let .ask(project, text):
            try ask(project: project, text: text, store)
        case .dismissAway:
            away.removeAll()
        case let .cancelJob(job):
            do {
                _ = try dependencies.jobs.cancel(chat: id, id: job)
            } catch {
                throw DuskError.stale
            }
        case let .stopAgent(agent):
            try stopAgent(agent)
        }
    }

    /// A new chat in `project`, unless the active chat is of the same kind, in it already
    /// and still empty.
    private func start(project: Int64?, temporary: Bool, _ store: ChatRouter) throws {
        let active = try store.active()
        if (active < 0) == temporary, try store.projectID(chat: active) == project,
           try store.history(active).isEmpty { return }
        if temporary {
            try store.startTemporary(project: project, created: stamp)
        } else {
            try store.newChat(project: project, created: stamp)
        }
    }

    /// Delete a chat, stopping its turn first, then its session folder once the chat is gone.
    /// Removing the folder is best effort: the chat is deleted either way.
    private func deleteChat(_ chat: Int64, _ store: any ChatStore) throws {
        if let turn, turn.chat == chat { abandon(turn) }
        stopAgents(chat: chat)
        dependencies.jobs.forget(chat: chat)
        dependencies.agents.forget(chat: chat)
        let folder = try store.folder(chat: chat)
        try store.delete(chat)
        reads.forget(chat: chat)
        guard let folders = dependencies.folders, case let .ready(path) = folder else { return }
        if chat < 0 { folders.removeTemporary(path) } else { try? folders.remove(path) }
    }

    private func configure(_ requested: Settings, remote: Bool, key: String?, _ store: any ChatStore) throws {
        var settings = requested
        let previous = try store.settings()
        // Profiles, the active one and consent change only through the provider requests
        // (MCP servers through the MCP methods, skills and agents through the catalog ones),
        // the theme only through `.theme` (a settings form opened before a theme change
        // must not put the old one back); with an active profile the endpoint is its own
        // and the model is saved with it.
        settings.profiles = previous.profiles
        settings.provider = previous.provider
        settings.consented = previous.consented
        settings.mcp = previous.mcp
        settings.catalog = previous.catalog
        settings.theme = previous.theme
        settings.themeMode = previous.themeMode
        if let index = previous.profiles.firstIndex(where: { $0.id == previous.provider }) {
            settings.endpoint = previous.profiles[index].endpoint
            if !settings.remoteModel.isBlank { settings.profiles[index].model = settings.remoteModel }
        }
        let same = settings.endpoint == previous.endpoint && settings.remoteModel == previous.remoteModel
        if same, previous.limitSource == "server" {
            // What the server said about its own window outranks anything typed or guessed.
            settings.autoLimit = previous.autoLimit
            settings.limitSource = previous.limitSource
        } else if !same || settings.autoLimit == 0 {
            settings.autoLimit = dependencies.planner.knownWindow(model: settings.remoteModel) ?? 0
            settings.limitSource = settings.autoLimit > 0 ? "family" : ""
        }
        try settings.validate(remote: remote)
        if previous.profiles.isEmpty {
            // A single unsaved provider: its key is never carried over to another server.
            if !remote { keys.removeAll() } else if settings.endpoint != previous.endpoint { keys[previous.endpoint] = nil }
        }
        try store.configure(settings)
        self.remote = remote
        if remote, let key { keys[settings.endpoint] = key }
    }

    func snapshot(_ store: any ChatStore, error: String?) throws -> Snapshot {
        let active = try store.active()
        let messages = try store.history(active)
        let settings = try store.settings()
        let projects = try store.projects()
        let attached = try store.projectID(chat: active)
        let policy = try store.policy(chat: active)
        let schedules = try store.schedules()
        // After every read above, so whatever they found is reported now.
        let tampering = store.takeTampering()
        if !tampering.isEmpty { reportTampering(tampering) }
        if tampering.contains(.settings) {
            remote = false
            keys.removeAll()
        }
        var usage = plan(settings, remote: remote, history: messages,
                         project: attached.flatMap { id in projects.first { $0.id == id } }, policy: policy, draft: 0).plan.usage
        let watched = turn.flatMap { $0.chat == active ? $0 : nil }
        usage.live = watched?.live ?? 0
        let running = dependencies.jobs.running
        return Snapshot(
            active: active, projects: projects, policy: policy, chats: try store.list(), messages: messages,
            settings: settings, usage: usage, remote: remote, hasKey: !(keys[settings.endpoint] ?? "").isEmpty, generating: turn?.chat,
            partial: watched?.partial ?? "", elapsed: turn?.elapsed ?? 0, command: turn?.pending?.command,
            running: turn?.running, thought: watched?.thought, spent: turn?.spent,
            error: tampering.isEmpty ? error : DuskError.tampered.code,
            tasks: try store.tasks(chat: active).nilIfEmpty,
            schedules: schedules.nilIfEmpty, away: away.nilIfEmpty,
            jobs: dependencies.jobs.jobs(chat: active).nilIfEmpty, runningJobs: running > 0 ? running : nil,
            agents: dependencies.agents.agents(chat: active).nilIfEmpty, awaiting: turn?.awaiting == true ? true : nil
        )
    }

    /// The plan for the next request of `chat`, the project it is attached to and the
    /// settings the turn is sent with (`TurnSettings`); `text` is the message to send.
    func plan(_ store: any ChatStore, chat: Int64, settings: Settings, remote: Bool, draft: Int,
              text: String = "") throws -> (plan: ContextPlan, project: Project?, settings: Settings) {
        let attached = try store.projectID(chat: chat)
        let project = try attached.flatMap { id in try store.projects().first { $0.id == id } }
        let found = plan(settings, remote: remote, history: try store.history(chat), project: project,
                         policy: try store.policy(chat: chat), draft: draft, text: text)
        return (found.plan, project, found.settings)
    }

    /// The chat's choices, mode and mentioned snippets applied to `stored`, and the
    /// project's instructions file added to its note, then planned.
    private func plan(_ stored: Settings, remote: Bool, history: [Message], project: Project?, policy: Policy,
                      draft: Int, text: String = "") -> (plan: ContextPlan, settings: Settings) {
        let planner = dependencies.planner
        let settings = TurnSettings.resolve(stored, policy: policy, catalog: prompts(), text: text,
                                            window: { planner.knownWindow(model: $0) })
        var project = project
        if var read = project, !stored.instructionsOff.contains(read.id), let file = dependencies.instructions(read) {
            read.note += (read.note.isBlank ? "" : "\n\n") + TurnSettings.instructions(file.text, file: file.file)
            project = read
        }
        let plan = planner.plan(settings: settings, remote: remote, history: history, project: project, policy: policy,
                                draft: draft)
        return (plan, settings)
    }
}
