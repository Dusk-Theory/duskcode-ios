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
            try store.setPolicy(chat: chat, policy: policy)
        case .summarize, .diff, .estimate, .markdown, .count, .models:
            throw DuskError.unavailable
        case let .zoom(percent):
            var settings = try store.settings()
            settings.zoom = percent
            try settings.validate(remote: remote)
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
        case .stop:
            try stop(store)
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
        let folder = try store.folder(chat: chat)
        try store.delete(chat)
        guard let folders = dependencies.folders, case let .ready(path) = folder else { return }
        if chat < 0 { folders.removeTemporary(path) } else { try? folders.remove(path) }
    }

    private func configure(_ requested: Settings, remote: Bool, key: String?, _ store: any ChatStore) throws {
        var settings = requested
        let previous = try store.settings()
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
        // A key is never carried over to another server.
        if !remote || settings.endpoint != previous.endpoint { self.key = "" }
        try store.configure(settings)
        self.remote = remote
        if remote, let key { self.key = key }
    }

    func snapshot(_ store: any ChatStore, error: String?) throws -> Snapshot {
        let active = try store.active()
        let messages = try store.history(active)
        let settings = try store.settings()
        let projects = try store.projects()
        let attached = try store.projectID(chat: active)
        let policy = try store.policy(chat: active)
        // After every read above, so whatever they found is reported now.
        let tampering = store.takeTampering()
        if tampering.contains(.settings) {
            remote = false
            key = ""
        }
        var usage = dependencies.planner.plan(
            settings: settings, remote: remote, history: messages,
            project: attached.flatMap { id in projects.first { $0.id == id } }, policy: policy, draft: 0
        ).usage
        let watched = turn.flatMap { $0.chat == active ? $0 : nil }
        usage.live = watched?.live ?? 0
        return Snapshot(
            active: active, projects: projects, policy: policy, chats: try store.list(), messages: messages,
            settings: settings, usage: usage, remote: remote, hasKey: !key.isEmpty, generating: turn?.chat,
            partial: watched?.partial ?? "", elapsed: turn?.elapsed ?? 0, command: turn?.pending?.command,
            error: tampering.isEmpty ? error : DuskError.tampered.code
        )
    }

    /// The plan for the next request of `chat` and the project it is attached to.
    func plan(_ store: any ChatStore, chat: Int64, settings: Settings, remote: Bool,
              draft: Int) throws -> (plan: ContextPlan, project: Project?) {
        let attached = try store.projectID(chat: chat)
        let project = try attached.flatMap { id in try store.projects().first { $0.id == id } }
        let plan = dependencies.planner.plan(settings: settings, remote: remote, history: try store.history(chat),
                                             project: project, policy: try store.policy(chat: chat), draft: draft)
        return (plan, project)
    }
}
