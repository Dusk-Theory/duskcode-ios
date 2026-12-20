import DuskCore
import Foundation
import Observation

/// The state every view reads and the only way views change it.
///
/// The engine pushes: `Engine.updates()` delivers `TurnProgress` while a turn runs and a
/// full `Snapshot` when it ends. All work is done one piece at a time in the order it was
/// asked for (`enqueue`).
@MainActor @Observable
final class ChatViewModel {
    @ObservationIgnored let engine: Engine
    @ObservationIgnored private let database: String

    let runs: AgentRuns
    let console: Console
    let commands: CommandGate
    /// Runs background commands (`JobBook` keeps them).
    let jobs: JobRunner
    /// Provider keys in the Keychain.
    let keys: ProviderKeys
    /// Model lists by endpoint, and the models picked lately.
    let catalog = ModelCatalog()

    /// nil until the database is open. A failed open leaves it nil with `error` set.
    private(set) var state: Snapshot?
    /// A message for the error alert: a "dusk." code (see `diagnostic`) or plain text.
    var error: String?
    /// Usage including the draft, nil while the draft is empty or being counted.
    private(set) var estimate: Usage?
    /// When the running turn started, for a ticking timer; nil when idle.
    private(set) var turnStarted: Date?
    /// Bumped when the chat must come to the front (a run notification was tapped): the
    /// workspace closes its sheet and drawer.
    private(set) var reveal = 0

    private var drafts: [Int64: String] = [:]
    /// Files stored for the next message of each chat, not yet sent (memory only).
    private var attached: [Int64: [Attachment]] = [:]
    /// Files being prepared and stored now.
    private(set) var attaching = 0
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var recount: Task<Void, Never>?
    @ObservationIgnored private var discovery: Task<Void, Never>?
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Draft of the active chat. Each chat keeps its own until the app quits.
    var draft: String { state.flatMap { drafts[$0.active] } ?? "" }
    /// Files waiting to go with the active chat's next message.
    var attachments: [Attachment] { state.flatMap { attached[$0.active] } ?? [] }

    /// `preferences` nil keeps the command mode in memory only (tests).
    init(engine: Engine = Engine(dependencies: .live(sealer: { try DatabaseKey().sealer() }, prompts: PromptFiles.library,
                                                     catalog: PromptFiles.catalog,
                                                     instructions: { PromptFiles.instructions($0) }, folders: .app,
                                                     incidents: AppLog.store, services: .app, jobs: .app,
                                                     agents: .app)),
         secrets: any SecretStore = KeychainSecretStore(), preferences: ProtectedPreferences? = ProtectedPreferences(),
         database: String? = nil, runs: AgentRuns = AgentRuns()) {
        self.engine = engine
        keys = ProviderKeys(secrets: secrets)
        self.runs = runs
        self.database = database ?? URL.applicationSupportDirectory.appending(path: "dusk.db").path(percentEncoded: false)
        if preferences != nil { InstallMarker.purgeLeftovers(database: self.database) }
        let console = Console(terminal: Terminal(diff: { engine.diff(before: $0, after: $1, partial: $2) }))
        self.console = console
        if let preferences {
            ProtectedPreferences.dropLegacy(from: .standard)
            preferences.dropRetired()
        }
        jobs = JobRunner(book: engine.jobs, terminal: console.terminal)
        commands = CommandGate(console: console, preferences: preferences, jobs: jobs)
        console.onIdle = { [weak self] in self?.reevaluate() }
        runs.onOpen = { [weak self] in self?.openRun() }
        updates = Task { [weak self] in
            for await update in engine.updates() {
                guard let self else { return }
                enqueue { await self.receive(update) }
            }
        }
        retry()
    }

    // MARK: Intents

    /// Open the database (again, after a failed start).
    func retry() {
        try? FileManager.default.createDirectory(at: URL(filePath: database).deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        execute(.open(path: database, plugins: ""))
    }

    /// The composer's text changed. Recounts the estimate after 150 ms of quiet.
    func edit(_ text: String) {
        guard let chat = state?.active else { return }
        drafts[chat] = text
        recount?.cancel()
        let files = attached[chat] ?? []
        if text.isBlank, files.isEmpty {
            estimate = nil
            return
        }
        recount = Task { [weak self, engine] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let usage = try? await engine.estimate(chat: chat, text: text, attachments: files)
            guard !Task.isCancelled else { return }
            self?.estimate = usage
        }
    }

    /// Apply a request. Failures land in `error`; `success` runs after the new state is
    /// published (sheets use it to close). `.toolResult` sends the reviewed output of the
    /// pending command together with its report.
    func execute(_ request: Request, success: @escaping @MainActor () -> Void = {}) {
        perform(request, success: success, failure: {})
    }

    /// `execute` for a message that must not be lost: `undelivered` runs when it fails.
    func deliver(_ request: Request, undelivered: @escaping @MainActor () -> Void) {
        perform(request, success: {}, failure: undelivered)
    }

    private func perform(_ request: Request, success: @escaping @MainActor () -> Void,
                         failure: @escaping @MainActor () -> Void) {
        if request == .stop {
            commands.stop()
            runs.finish()
        }
        enqueue { [self] in
            do {
                let old = state?.active
                if Self.startsTurn(request), state?.generating == nil {
                    runs.begin(stop: { [weak self] in self?.execute(.stop) },
                               warning: { [weak self] key in self?.error = uiString(key, table: .background) })
                }
                let previous = state
                let next = try await apply(request)
                if case .sendNow = request, previous?.generating != nil {
                    commands.turnReplaced()
                    turnStarted = nil
                }
                if previous?.generating != nil, next.generating == nil { console.cancelTool() }
                await publish(next)
                if needsDiscovery(request, previous, next) { discoverWindow(next) }
                if request == .delete, let old { drafts[old] = nil }
                if case let .deleteChat(id) = request { drafts[id] = nil; attached[id] = nil }
                if case let .sendAttached(_, files) = request, let old { attached[old]?.removeAll(where: files.contains) }
                if old != next.active || changesEstimate(request) {
                    estimate = nil
                    edit(draft)
                }
                if case let .send(text) = request, draft == text { edit("") }
                if case let .sendAttached(text, _) = request, draft == text { edit("") }
                success()
            } catch is CancellationError {
                failure()
            } catch {
                self.error = Self.message(error) ?? uiString("request_failed", table: .common)
                failure()
            }
            runs.reflect(state, commands)
        }
    }

    /// A single confirmation covers the pending command and its result.
    func approveCommand(_ command: Command) {
        guard let state else { return }
        commands.approve(command, in: state)
        reevaluate()
    }

    /// Continue after a checkpoint or repeat pause (the views' replacement for
    /// `commands.resume`).
    func resume(_ command: Command) {
        commands.resume(command)
        reevaluate()
    }

    /// Handoff notes for the active chat. Throws a `DuskError` or a provider message.
    func summarize(_ s: Snapshot) async throws -> String {
        try await engine.summarize(chat: s.active, endpoint: s.settings.endpoint, model: s.settings.remoteModel)
    }

    func models(endpoint: String, key: String?, proxies: [String]? = nil) async throws -> [ModelInfo] {
        try await engine.models(endpoint: endpoint, key: key, proxies: proxies)
    }

    /// Messages of saved chats holding `text` (`Engine.search`); nothing on failure.
    func search(_ text: String) async -> [SearchHit] {
        (try? await engine.search(text)) ?? []
    }

    // MARK: Attachments

    /// Store a picked file for the active chat's next message (`Engine.addSource`).
    func attach(_ data: Data, name: String, type: String?) {
        guard let chat = state?.active else { return }
        guard (attached[chat]?.count ?? 0) + attaching < Attachment.perMessage else {
            error = uiString("too_many_attachments", table: .composer, Attachment.perMessage)
            return
        }
        attaching += 1
        Task { [weak self, engine] in
            let result: Result<Attachment, any Error>
            do {
                result = .success(try await engine.addSource(chat: chat, data: data, name: name, type: type))
            } catch {
                result = .failure(error)
            }
            self?.attached(result, chat: chat)
        }
    }

    private func attached(_ result: Result<Attachment, any Error>, chat: Int64) {
        attaching -= 1
        switch result {
        case let .success(attachment):
            attached[chat, default: []].append(attachment)
            // The chat may have got its session folder just now.
            execute(.refresh)
            if state?.active == chat { edit(drafts[chat] ?? "") }
        case let .failure(failure):
            error = Self.message(failure) ?? uiString("request_failed", table: .common)
        }
    }

    /// Take files off the active chat's next message without deleting them: they wait with a
    /// queued message.
    func keepAside(_ files: [Attachment]) {
        guard let chat = state?.active, !files.isEmpty else { return }
        attached[chat]?.removeAll(where: files.contains)
        edit(drafts[chat] ?? "")
    }

    /// Put files back on the active chat's next message, in front of those there.
    func putBack(_ files: [Attachment]) {
        guard let chat = state?.active, !files.isEmpty else { return }
        attached[chat] = files + (attached[chat] ?? [])
        edit(drafts[chat] ?? "")
    }

    /// Take a file off the next message and delete it.
    func detach(_ attachment: Attachment) {
        guard let chat = state?.active else { return }
        attached[chat]?.removeAll { $0.id == attachment.id }
        edit(drafts[chat] ?? "")
        Task { [engine] in try? await engine.removeSource(chat: chat, attachment) }
    }

    /// Where an attachment's file lies, for thumbnails and QuickLook.
    nonisolated func sourceURL(_ attachment: Attachment) -> URL? {
        engine.sourceURL(attachment)
    }

    // MARK: Prompts

    func prompts() async -> PromptCatalog {
        await engine.prompts()
    }

    func savePrompt(_ prompt: Prompt) async throws {
        try await engine.savePrompt(prompt)
    }

    func deletePrompt(_ prompt: Prompt) async throws {
        try await engine.deletePrompt(prompt.kind, name: prompt.name)
    }

    /// Parse answer text for display. Safe to call off the main actor.
    nonisolated func markdown(_ text: String) -> [MarkdownBlock] {
        engine.markdown(text)
    }

    /// Tokens in a text. Safe to call off the main actor.
    nonisolated func count(_ text: String) -> Int {
        engine.count(text)
    }

    /// Bring the chat to the front and select the one whose turn is running or just ended.
    func openRun() {
        reveal &+= 1
        guard let state, let id = state.generating ?? runs.lastChat else { return }
        if id != state.active, state.chats.contains(where: { $0.id == id }) { execute(.select(id: id)) }
    }

    // MARK: Serial work

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = tail
        tail = Task {
            await previous?.value
            await work()
        }
    }

    /// Let the command gate look at the current state again.
    func reevaluate() {
        enqueue { [self] in
            guard let state else { return }
            await publish(state)
            runs.reflect(self.state, commands)
        }
    }

    private func receive(_ update: EngineUpdate) async {
        guard let current = state else { return }
        switch update {
        case let .progress(progress):
            guard current.generating == progress.chat else { return }
            await publish(current.applying(progress))
        case let .snapshot(next):
            if current.generating != nil, next.generating == nil { console.cancelTool() }
            await publish(next)
        }
        runs.reflect(state, commands)
    }

    // MARK: Requests

    private func exchange(_ request: Request) async throws -> Snapshot {
        guard case let .toolResult(result) = request else { return try await engine.execute(request) }
        guard let state else { throw DuskError.notOpen }
        return state.applying(try await engine.submit(result))
    }

    private func apply(_ request: Request) async throws -> Snapshot {
        let next = try await exchange(request)
        switch request {
        case .open:
            do {
                return try await keys.restore(next, engine: engine)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                self.error = uiString("restore_failed", table: .settings)
                return try await engine.execute(.refresh)
            }
        case let .saveProvider(profile, key?) where !key.isEmpty:
            // The engine has the key for this session either way; only the next launch
            // would miss it.
            do { try keys.save(key, for: profile) } catch { self.error = uiString("key_failed", table: .settings) }
        case let .forgetProvider(id):
            do { try keys.forget(id) } catch { self.error = uiString("key_failed", table: .settings) }
        default:
            break
        }
        return next
    }

    private func publish(_ next: Snapshot) async {
        show(next)
        // A native call the chat's mode lets through runs without a dialog.
        if let command = commands.allowed(next) { return execute(.approveTool(id: command.id)) }
        guard let result = commands.update(next) else { return }
        do {
            show(try await exchange(.toolResult(result)))
        } catch is CancellationError {
        } catch {
            commands.submissionFailed(result)
            self.error = Self.message(error) ?? uiString("output_failed", table: .terminal)
        }
    }

    private func show(_ next: Snapshot) {
        var next = next
        if next.error == DuskError.tampered.code {
            // Shown once: the state keeps no copy that a later merge could show again.
            error = uiString("settings_tampered", table: .settings)
            next.error = nil
        }
        state = next
        if let message = next.error { error = message }
        if next.generating == nil {
            turnStarted = nil
        } else if turnStarted == nil {
            turnStarted = Date(timeIntervalSinceNow: -Double(next.elapsed) / 1000)
        }
    }

    // Some compatible endpoints only implement Chat Completions, so failures are silent.
    private func discoverWindow(_ s: Snapshot) {
        discovery?.cancel()
        let settings = s.settings
        guard s.remote, settings.limitSource != "server" else { return }
        discovery = Task { [weak self] in
            guard let self, let catalog = try? await models(endpoint: settings.endpoint, key: nil), !Task.isCancelled,
                  let model = catalog.first(where: { $0.id == settings.remoteModel }), let limit = model.limit else { return }
            execute(.catalogLimit(endpoint: settings.endpoint, model: model.id, limit: limit))
        }
    }

    /// The text to show for an error: the diagnostic code, the view model's own message, or
    /// the system's description.
    private static func message(_ error: any Error) -> String? {
        if let error = error as? DuskError { return error.code }
        let text = error.localizedDescription
        return text.isEmpty ? nil : text
    }
}
