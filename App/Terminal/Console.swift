// One command at a time on the terminal screen, the command history, and the result of the
// model's command awaiting review. A line typed at the prompt runs with the terminal's
// keyboard (`Console+Input`); every other run (the model's commands, code blocks, the file
// check) gets no input and shows its command line and its output made safe (`SafeOutput`).
import DuskCore
import DuskShell
import Foundation
import Observation

@MainActor @Observable
final class Console {
    /// A typed line runs until it ends or the user stops it: the time limit is for runs
    /// nobody watches.
    static let typedTimeout = 24 * 60 * 60

    @ObservationIgnored let terminal: Terminal
    @ObservationIgnored private let historyFile: CommandHistoryFile?
    @ObservationIgnored private let defaults: UserDefaults?

    /// The terminal screen: one for the app, shown by whichever panel is open.
    @ObservationIgnored let screen = TerminalScreen()
    /// The user's commands for ↑/↓, saved across launches (D19).
    @ObservationIgnored var history: CommandHistory
    /// The line being typed, at the prompt or for a running program.
    @ObservationIgnored var editor = LineEditor(limit: Limits.command)
    /// The keyboard of the typed line that runs now.
    @ObservationIgnored var keyboard: ShellInput?
    /// The prompt's unfinished line, put aside while another run shows.
    @ObservationIgnored var draft = ""
    /// Where the next manual command starts, relative to the workspace.
    private(set) var folder: String
    private var job: Task<Void, Never>?
    /// The running command was requested by the model.
    private(set) var runningTool = false
    var busy: Bool { job != nil }
    /// Output of the model's command `id`, kept until the next one finishes.
    private(set) var reviewed: (id: Int64, execution: Execution)?
    /// A link tapped in the terminal, waiting for the user to open it.
    var link: URL?
    /// Bumped by Cmd-F in the terminal.
    var findRequest = 0
    /// Called after every run ends, finished or cancelled. Set by `ChatViewModel`.
    @ObservationIgnored var onIdle: (() -> Void)?
    /// Close the terminal (Ctrl-D at an empty prompt) and stop the model's command (Ctrl-C
    /// while it runs); set by the panel on screen.
    @ObservationIgnored var closeTerminal: () -> Void = {}
    @ObservationIgnored var stopTool: () -> Void = {}

    /// `storage` nil keeps history and folder in memory only (tests).
    init(terminal: Terminal, storage: URL? = Console.storage, defaults: UserDefaults? = .standard) {
        self.terminal = terminal
        self.defaults = defaults
        historyFile = storage.map { CommandHistoryFile(url: $0.appending(path: "history.json")) }
        history = historyFile?.load() ?? CommandHistory()
        let saved = defaults?.string(forKey: Self.folderKey) ?? ""
        folder = WorkingFolder.accepts(saved, in: IOSSystemShell.workspace) ? saved : ""
        attachScreen()
    }

    /// Application Support/terminal: outside the shared workspace, so the Files app cannot
    /// read the history.
    nonisolated static var storage: URL {
        URL.applicationSupportDirectory.appending(path: "terminal", directoryHint: .isDirectory)
    }

    private static let folderKey = "terminal_folder"

    func prepare(root: String) async throws {
        try await terminal.prepare(root: root)
    }

    // MARK: Running

    /// Start a command unless one is running. With `request` it is the model's command and
    /// runs in the request's project; otherwise in `root` (a code block). Neither gets
    /// keyboard input, so a program that waits for it is refused with an explanation.
    /// `onFinish` gets nil when cancelled.
    func run(_ text: String, seconds: Int, request: Command? = nil, root: String = "",
             onFinish: ((Execution?) -> Void)? = nil) {
        let terminal = terminal
        let folder = request?.root ?? root
        let source: Source = request == nil ? .user : .agent
        let requester: ShellRequester = request.map { $0.unattended ? .unattended : .agent(turn: $0.message) } ?? .user
        if let refusal = InteractiveCommand.refusal(text) {
            let message = Self.interactiveHint(refusal)
            let refused = Execution(command: text, output: message, root: folder, text: message)
            launch(text, source: source, folder: folder, request: request, onFinish: onFinish) { _ in refused }
            return
        }
        launch(text, source: source, folder: folder, request: request, onFinish: onFinish) { events in
            try await terminal.execute(text, timeout: seconds, root: folder, requester: requester, events: events)
        }
    }

    /// Why a program that waits for the keyboard did not run, and the form that works.
    private static func interactiveHint(_ refusal: InteractiveCommand.Refusal) -> String {
        switch refusal.kind {
        case .screen: uiString("interactive_hint", table: .terminal, refusal.program)
        case .remoteShell: uiString("interactive_ssh", table: .terminal)
        case .sftp: uiString("interactive_sftp", table: .terminal)
        case .repl: uiString("interactive_repl", table: .terminal, refusal.program)
        }
    }

    /// Run a line typed at the prompt in the terminal's working folder, with colours and the
    /// keyboard, and remember it.
    func submit(_ line: String) {
        guard !busy else { return }
        guard !line.isBlank else {
            showPrompt()
            return
        }
        history.record(line)
        saveHistory()
        let input = ShellInput()
        keyboard = input
        let terminal = terminal
        let start = folder
        launch(line, source: .typed, folder: start, request: nil, onFinish: { [weak self] execution in
            guard let self, let next = execution?.folder, next != folder else { return }
            folder = next
            defaults?.set(next, forKey: Self.folderKey)
        }) { events in
            try await terminal.execute(line, timeout: Self.typedTimeout, root: start, colors: true, input: input,
                                       requester: .user, events: events)
        }
    }

    func checkFiles(seconds: Int, root: String = "") {
        let terminal = terminal
        launch(uiString("check_files", table: .terminal), source: .user, folder: root, request: nil,
               onFinish: nil, shows: \.output) { _ in
            try await terminal.checkWorkspace(timeout: seconds, root: root)
        }
    }

    /// Who started a run: typed at the prompt, a code block or the file check, or the model.
    enum Source { case typed, user, agent }

    private func launch(_ command: String, source: Source, folder: String, request: Command?,
                        onFinish: ((Execution?) -> Void)?, shows: KeyPath<Execution, String> = \.text,
                        _ action: @escaping @Sendable (_ events: @escaping ShellEvents) async throws -> Execution) {
        guard !busy else { return }
        runningTool = request != nil
        let output = RunOutput(raw: source == .typed, screen: screen)
        if source != .typed {
            putPromptAside()
            screen.write(TerminalText.commandLine(command, user: source == .user, folder: folder))
        }
        let awake = request == nil ? KeepAwake() : nil
        let buffer = StreamBuffer()
        // A typed line may be a program the user types into: its echo must come back quickly.
        let delay = source == .typed ? 8 : 30
        let events: ShellEvents = { event in
            guard buffer.add(event) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                MainActor.assumeIsolated { output.show(buffer.take()) }
            }
        }
        job = Task { [weak self] in
            var completed = try? await action(events)
            if Task.isCancelled { completed = nil }
            awake?.end()
            output.show(buffer.take())
            guard let self else { return }
            let end: CommandEnd
            if let completed {
                end = completed.report.code.map { .exited(Int32(clamping: $0)) } ?? .failed
                output.finish(final: completed[keyPath: shows])
                if let request { reviewed = (request.id, completed) }
            } else {
                end = .stopped
                output.finish(final: "")
            }
            screen.write(TerminalText.ending(end))
            keyboard = nil
            runningTool = false
            job = nil
            onFinish?(completed)
            showPrompt()
            onIdle?()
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

    // MARK: History and folder

    func clearHistory() {
        history.clear()
        saveHistory()
    }

    /// Start manual commands in `root` again (another project was chosen).
    func enter(_ root: String) {
        let next = WorkingFolder.accepts(root, in: IOSSystemShell.workspace) ? root : ""
        defaults?.set(next, forKey: Self.folderKey)
        guard next != folder else { return }
        folder = next
        if !busy { redrawPrompt() }
    }

    func saveHistory() {
        // A failed write only means the history is not there next launch.
        try? historyFile?.save(history)
    }
}

/// What one run puts on the screen: a typed line's output as it is, any other run's output
/// through `SafeOutput`, and at the end what the result adds to the streamed text.
@MainActor private final class RunOutput {
    private let raw: Bool
    private let screen: TerminalScreen
    private var safe = SafeOutput()
    private var streamed = Data()

    init(raw: Bool, screen: TerminalScreen) {
        self.raw = raw
        self.screen = screen
    }

    func show(_ data: Data) {
        guard !data.isEmpty else { return }
        if raw {
            screen.write(output: [UInt8](data))
        } else {
            streamed.append(data)
            screen.write(safe.feed(data))
        }
    }

    func finish(final: String) {
        if raw {
            // A program that ended without restoring the terminal (a crash, a kill) must not
            // leave its modes to the prompt: main screen, normal cursor keys, no bracketed
            // paste or mouse reports, a visible cursor, plain colours. Leaving the alternate
            // screen also restores the saved cursor, so it is sent only when still on it.
            if screen.isAlternate { screen.write("\u{1B}[?1049l") }
            screen.write("\u{1B}[?1l\u{1B}>\u{1B}[?2004l\u{1B}[?1000l\u{1B}[?1002l\u{1B}[?1003l"
                + "\u{1B}[?1006l\u{1B}[?25h\u{1B}[0m")
            return
        }
        screen.write(safe.finish())
        let extra = TerminalText.remainder(final, after: String(decoding: streamed, as: UTF8.self))
        screen.write(safe.feed(extra))
        screen.write(safe.finish())
    }
}

/// Output of the running command, gathered on the shell's threads and moved to the main
/// actor in batches, so a chatty command does not redraw per chunk.
private final class StreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var scheduled = false

    /// Keep `event`; true when the caller must schedule a drain.
    func add(_ event: ShellEvent) -> Bool {
        lock.withLock {
            switch event {
            case let .output(chunk): data.append(chunk)
            }
            if scheduled { return false }
            scheduled = true
            return true
        }
    }

    func take() -> Data {
        lock.withLock {
            defer {
                data = Data()
                scheduled = false
            }
            return data
        }
    }
}
