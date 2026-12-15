// One command at a time, the terminal's scrollback and history, and the result of the
// model's command awaiting review.
import DuskCore
import DuskShell
import Foundation
import Observation

@MainActor @Observable
final class Console {
    @ObservationIgnored private let terminal: Terminal
    @ObservationIgnored private let historyFile: CommandHistoryFile?
    @ObservationIgnored private let defaults: UserDefaults?

    /// Every command of this launch, the user's and the agent's, as the terminal draws it.
    private(set) var session = TerminalSession()
    /// The user's commands for ↑/↓, saved across launches (D19).
    @ObservationIgnored private(set) var history: CommandHistory
    /// Where the next manual command starts, relative to the workspace.
    private(set) var folder: String
    /// Text at the prompt.
    var draft = ""
    private var job: Task<Void, Never>?
    /// The running command was requested by the model.
    private(set) var runningTool = false
    /// The running command waits outside the app (Shortcuts, a-Shell): for the agent's run
    /// that counts as waiting for the user.
    private(set) var waitingOutside = false
    var busy: Bool { job != nil }
    /// Output of the model's command `id`, kept until the next one finishes.
    private(set) var reviewed: (id: Int64, execution: Execution)?
    /// Called after every run ends, finished or cancelled. Set by `ChatViewModel`.
    @ObservationIgnored var onIdle: (() -> Void)?

    /// `storage` nil keeps history and folder in memory only (tests).
    init(terminal: Terminal, storage: URL? = Console.storage, defaults: UserDefaults? = .standard) {
        self.terminal = terminal
        self.defaults = defaults
        historyFile = storage.map { CommandHistoryFile(url: $0.appending(path: "history.json")) }
        history = historyFile?.load() ?? CommandHistory()
        let saved = defaults?.string(forKey: Self.folderKey) ?? ""
        folder = WorkingFolder.accepts(saved, in: IOSSystemShell.workspace) ? saved : ""
    }

    /// Application Support/terminal: outside the shared workspace, so the Files app and
    /// a-Shell cannot read the history.
    nonisolated static var storage: URL {
        URL.applicationSupportDirectory.appending(path: "terminal", directoryHint: .isDirectory)
    }

    private static let folderKey = "terminal_folder"

    func prepare(root: String, termux: Bool) async throws {
        try await terminal.prepare(root: root, termux: termux)
    }

    // MARK: Running

    /// Start a command unless one is running. With `request` it is the model's command and
    /// runs in the request's project; otherwise in `root`. `onFinish` gets nil when cancelled.
    func run(_ text: String, termux: Bool, seconds: Int, request: Command? = nil, root: String = "",
             onFinish: ((Execution?) -> Void)? = nil) {
        let terminal = terminal
        let folder = request?.root ?? root
        launch(text, source: request == nil ? .user : .agent, termux: termux, folder: folder, request: request,
               onFinish: onFinish) { events in
            try await terminal.execute(text, termux: termux, timeout: seconds, root: folder, events: events)
        }
    }

    /// Run the prompt's line as the user's command in the terminal's working folder, with
    /// colours, and remember it.
    func submit(termux: Bool, seconds: Int) {
        let line = draft
        guard !busy, !line.isBlank else { return }
        draft = ""
        history.record(line)
        saveHistory()
        if let program = CommandRoute.interactive(line) {
            let id = session.begin(line, source: .user, environment: environmentName(termux), folder: folder)
            session.finish(id, status: .failed, final: uiString("interactive_hint", table: .terminal, program))
            return
        }
        let terminal = terminal
        let start = folder
        launch(line, source: .user, termux: termux, folder: start, request: nil, onFinish: { [weak self] execution in
            guard let self, let next = execution?.folder, next != folder else { return }
            folder = next
            defaults?.set(next, forKey: Self.folderKey)
        }) { events in
            try await terminal.execute(line, termux: termux, timeout: seconds, root: start, colors: true, events: events)
        }
    }

    func checkFiles(termux: Bool, seconds: Int, root: String = "") {
        let terminal = terminal
        launch(uiString("check_files", table: .terminal), source: .user, termux: termux, folder: root, request: nil,
               onFinish: nil, shows: \.output) { _ in
            try await terminal.checkWorkspace(termux: termux, timeout: seconds, root: root)
        }
    }

    private func launch(_ command: String, source: TerminalBlock.Source, termux: Bool, folder: String,
                        request: Command?, onFinish: ((Execution?) -> Void)?, shows: KeyPath<Execution, String> = \.text,
                        _ action: @escaping @Sendable (_ events: @escaping ShellEvents) async throws -> Execution) {
        guard !busy else { return }
        runningTool = request != nil
        let id = session.begin(command, source: source, environment: environmentName(termux), folder: folder)
        let awake = request == nil ? KeepAwake() : nil
        let buffer = StreamBuffer()
        // Held only while the command runs.
        let console = self
        let events: ShellEvents = { event in
            guard buffer.add(event) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30)) {
                MainActor.assumeIsolated { console.drain(buffer, into: id) }
            }
        }
        job = Task { [weak self] in
            var completed = try? await action(events)
            if Task.isCancelled { completed = nil }
            awake?.end()
            guard let self else { return }
            drain(buffer, into: id)
            if let completed {
                let status: TerminalBlock.Status = completed.report.code.map { .exited(Int32(clamping: $0)) } ?? .failed
                session.finish(id, status: status, final: completed[keyPath: shows])
                if let request { reviewed = (request.id, completed) }
            } else {
                session.finish(id, status: .stopped)
            }
            runningTool = false
            waitingOutside = false
            job = nil
            onFinish?(completed)
            onIdle?()
        }
    }

    /// Move streamed output and the latest wait from `buffer` into block `id`.
    private func drain(_ buffer: StreamBuffer, into id: Int) {
        let (data, wait) = buffer.take()
        if !data.isEmpty { session.append(data, to: id) }
        if wait != nil { waitingOutside = true }
        switch wait {
        case .shortcut: session.mark(id, .waiting(uiString("waiting_shortcut", table: .terminal)))
        case .aShell: session.mark(id, .waiting(uiString("waiting_ashell", table: .terminal)))
        case nil: break
        }
    }

    func cancelTool() {
        if runningTool { cancel() }
    }

    func cancel() {
        guard let job else { return }
        job.cancel()
        let terminal = terminal
        Task { await terminal.cancel() }
    }

    // MARK: Prompt

    /// Show text in the scrollback without a prompt (completion candidates, a refused paste).
    func note(_ text: String) {
        session.note(text)
    }

    /// Empty the scrollback (^L); a running command stays.
    func clear() {
        session.clear()
    }

    /// ↑ at the prompt.
    func recallPrevious() {
        if let line = history.previous(draft) { draft = line }
    }

    /// ↓ at the prompt.
    func recallNext() {
        if let line = history.next() { draft = line }
    }

    func clearHistory() {
        history.clear()
        saveHistory()
    }

    /// Start manual commands in `root` again (another project was chosen).
    func enter(_ root: String) {
        folder = WorkingFolder.accepts(root, in: IOSSystemShell.workspace) ? root : ""
        defaults?.set(folder, forKey: Self.folderKey)
    }

    private func saveHistory() {
        // A failed write only means the history is not there next launch.
        try? historyFile?.save(history)
    }
}

/// Output and waits of the running command, gathered on the shell's threads and moved to
/// the main actor in batches, so a chatty command does not redraw per chunk.
private final class StreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var wait: ShellWait?
    private var scheduled = false

    /// Keep `event`; true when the caller must schedule a drain.
    func add(_ event: ShellEvent) -> Bool {
        lock.withLock {
            switch event {
            case let .output(chunk): data.append(chunk)
            case let .waiting(next): wait = next
            }
            if scheduled { return false }
            scheduled = true
            return true
        }
    }

    func take() -> (Data, ShellWait?) {
        lock.withLock {
            defer {
                data = Data()
                wait = nil
                scheduled = false
            }
            return (data, wait)
        }
    }
}
