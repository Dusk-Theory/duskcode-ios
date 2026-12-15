import DuskCore
import Foundation
import Observation
import Security

/// The state every view reads and the only way views change it.
///
/// The engine pushes: `Engine.updates()` delivers `TurnProgress` while a turn runs and a
/// full `Snapshot` when it ends. All work is done one piece at a time in the order it was
/// asked for (`enqueue`).
@MainActor @Observable
final class ChatViewModel {
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let database: String

    let runs: AgentRuns
    let console: Console
    let commands: CommandGate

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
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var recount: Task<Void, Never>?
    @ObservationIgnored private var discovery: Task<Void, Never>?
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Draft of the active chat. Each chat keeps its own until the app quits.
    var draft: String { state.flatMap { drafts[$0.active] } ?? "" }

    /// `preferences` nil keeps the command mode in memory only (tests).
    init(engine: Engine = Engine(dependencies: .live(sealer: { try DatabaseKey().sealer() }, folders: .app)),
         secrets: any SecretStore = KeychainSecretStore(), preferences: ProtectedPreferences? = ProtectedPreferences(),
         database: String? = nil, runs: AgentRuns = AgentRuns()) {
        self.engine = engine
        self.secrets = secrets
        self.runs = runs
        self.database = database ?? URL.applicationSupportDirectory.appending(path: "dusk.db").path(percentEncoded: false)
        if preferences != nil { InstallMarker.purgeLeftovers(database: self.database) }
        let console = Console(terminal: Terminal(diff: { engine.diff(before: $0, after: $1, partial: $2) }))
        self.console = console
        if preferences != nil { ProtectedPreferences.dropLegacy(from: .standard) }
        commands = CommandGate(console: console, preferences: preferences)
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
        if text.isBlank {
            estimate = nil
            return
        }
        recount = Task { [weak self, engine] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let usage = try? await engine.estimate(chat: chat, text: text)
            guard !Task.isCancelled else { return }
            self?.estimate = usage
        }
    }

    /// Apply a request. Failures land in `error`; `success` runs after the new state is
    /// published (sheets use it to close). `.toolResult` sends the reviewed output of the
    /// pending command together with its report.
    func execute(_ request: Request, success: @escaping @MainActor () -> Void = {}) {
        if request == .stop {
            commands.stop()
            runs.finish()
        }
        enqueue { [self] in
            do {
                let old = state?.active
                if case .send = request, state?.generating == nil {
                    runs.begin(stop: { [weak self] in self?.execute(.stop) },
                               warning: { [weak self] key in self?.error = uiString(key, table: .background) })
                }
                let previous = state
                let next = try await apply(request)
                if previous?.generating != nil, next.generating == nil { console.cancelTool() }
                await publish(next)
                if needsDiscovery(request, previous, next) { discoverWindow(next) }
                if request == .delete, let old { drafts[old] = nil }
                if case let .deleteChat(id) = request { drafts[id] = nil }
                if old != next.active || changesEstimate(request) {
                    estimate = nil
                    edit(draft)
                }
                if case let .send(text) = request, draft == text { edit("") }
                success()
            } catch is CancellationError {
            } catch {
                self.error = Self.message(error) ?? uiString("request_failed", table: .common)
            }
            runs.reflect(state, commands)
        }
    }

    /// Continue after a checkpoint or repeat pause (the views' replacement for
    /// `commands.resume`).
    func resume(_ command: Command) {
        commands.resume(command)
        reevaluate()
    }

    /// Run the model's waiting command once in the built-in shell (D20).
    func runBuiltInOnce(_ command: Command) {
        commands.runBuiltInOnce(command)
        reevaluate()
    }

    /// The user may have set up a-Shell: let the waiting command go on.
    func retryShell() {
        if commands.retryShell() { reevaluate() }
    }

    /// Handoff notes for the active chat. Throws a `DuskError` or a provider message.
    func summarize(_ s: Snapshot) async throws -> String {
        try await engine.summarize(chat: s.active, endpoint: s.settings.endpoint, model: s.settings.remoteModel)
    }

    func models(endpoint: String, key: String?) async throws -> [ModelInfo] {
        try await engine.models(endpoint: endpoint, key: key)
    }

    /// Parse answer text for display. Safe to call off the main actor.
    nonisolated func markdown(_ text: String) -> [MarkdownBlock] {
        engine.markdown(text)
    }

    /// Tokens in a text. Safe to call off the main actor.
    nonisolated func count(_ text: String) -> Int {
        engine.count(text)
    }

    /// A `duskcode://` URL. Only the a-Shell Shortcut's callbacks are accepted; any other
    /// app can open the scheme, so nothing else is acted on.
    func open(_ url: URL) {
        _ = AShellShortcut.handle(url)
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
    private func reevaluate() {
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
        guard case var .toolResult(result) = request else { return try await engine.execute(request) }
        guard let state else { throw DuskError.notOpen }
        if let reviewed = console.reviewed, reviewed.id == result.id { result.report = reviewed.execution.report }
        return state.applying(try await engine.submit(result))
    }

    private func apply(_ request: Request) async throws -> Snapshot {
        let previous = state
        var command = request
        if case let .configure(settings, remote, key) = request, !remote {
            var settings = settings
            settings.rememberProvider = false
            command = .configure(settings: settings, remote: remote, key: key)
        }
        if case let .configure(settings, _, key) = command, settings.rememberProvider, key == nil,
           let previous, previous.hasKey, !previous.settings.rememberProvider {
            throw Failure(message: uiString("reenter_key", table: .settings))
        }
        let next = try await exchange(command)
        if case .open = command, next.settings.rememberProvider, !next.remote {
            do {
                let endpoint = next.settings.endpoint
                guard let key = try secrets.secret(Self.secretName, endpoint: endpoint)
                    ?? ProviderVault().adopt(endpoint: endpoint, into: secrets, name: Self.secretName) else {
                    throw SecretFailure.store(errSecItemNotFound)
                }
                return try await engine.execute(.configure(settings: next.settings, remote: true, key: key))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                self.error = uiString("restore_failed", table: .settings)
                return try await engine.execute(.configure(settings: forgetting(next.settings), remote: false, key: nil))
            }
        }
        if case let .configure(_, _, key) = command {
            do {
                if next.settings.rememberProvider {
                    if key != nil || previous?.settings.rememberProvider != true
                        || previous?.settings.endpoint != next.settings.endpoint {
                        try secrets.save(key ?? "", name: Self.secretName, endpoint: next.settings.endpoint)
                    }
                } else if previous?.settings.rememberProvider == true {
                    try secrets.delete(Self.secretName)
                }
            } catch {
                self.error = uiString("key_failed", table: .settings)
                return try await engine.execute(.configure(settings: forgetting(next.settings), remote: false, key: nil))
            }
        }
        return next
    }

    /// The Keychain name of the provider key.
    private static let secretName = SecretBinding.provider("default")

    private func publish(_ next: Snapshot) async {
        show(next)
        guard let result = commands.update(next) else { return }
        do {
            show(try await exchange(.toolResult(result)))
        } catch is CancellationError {
        } catch {
            commands.requireReview(next.command)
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

    private func needsDiscovery(_ request: Request, _ previous: Snapshot?, _ next: Snapshot) -> Bool {
        switch request {
        case .open:
            return true
        case let .configure(_, _, key):
            return key != nil || previous?.remote != next.remote || previous?.settings.endpoint != next.settings.endpoint
                || previous?.settings.remoteModel != next.settings.remoteModel
        default:
            return false
        }
    }

    private func changesEstimate(_ request: Request) -> Bool {
        switch request {
        case .context, .pin, .saveProject, .attach, .forgetProject, .configure: true
        default: false
        }
    }

    private func forgetting(_ settings: Settings) -> Settings {
        var settings = settings
        settings.rememberProvider = false
        return settings
    }

    private struct Failure: Error {
        let message: String
    }

    /// The text to show for an error: the diagnostic code, the view model's own message, or
    /// the system's description.
    private static func message(_ error: any Error) -> String? {
        if let error = error as? DuskError { return error.code }
        if let error = error as? Failure { return error.message }
        let text = error.localizedDescription
        return text.isEmpty ? nil : text
    }
}
