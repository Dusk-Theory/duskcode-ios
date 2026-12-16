// The built-in environment: ios_system in-process (`import IOSSystem`) with dash, a-Shell's
// shell. Every line, typed at the terminal or asked for by the model, runs as `dash -c LINE`
// through ios_system on one serial queue: lists, pipes, `$()`, functions, `if`/`for`, scripts
// with positional parameters; dash starts each command through ios_system again. `sh -c` is
// dash too (`dusk_sh_main`); ios_system gives `sh FILE` and `#!/bin/sh` scripts to dash. Output
// goes through pipes drained on other threads (`OutputDrain`), stop and time limit through
// ios_kill(). stdin and the tty are /dev/null, except for a line typed at the terminal prompt,
// which reads the keyboard (`ShellInput`). The UI keeps the directory the line ended in.
//
// One request must not change what later ones do: before and after each, the environment,
// umask and C locale return to the state captured after setup (`ProcessBaseline`). PATH is
// a-Shell's: ~/Documents/bin, ~/Library/bin, then the app's bin (`pkg`, an empty file per
// listed command so that dash finds it). `alias` is not listed: ios_system keeps aliases for
// the whole process. What stays shared (session, signal handlers, descriptors, files) is in
// Packages/IOSSystem/NATIVE.md. A command that cannot be stopped (its thread still runs 5 s
// after a stop, `ShellRun`'s watchdog) taints the shell until the app restarts (`ShellTaint`).
import DuskShell
import Foundation
import IOSSystem

final class IOSSystemShell: Shell, @unchecked Sendable {
    /// ios_system keys its sessions by pointer: one for the lifetime of the process. A fresh
    /// session per request would isolate nothing more: aliases are process-wide in
    /// ios_system, the working directory is set before every command, and what else a session
    /// holds (`cd -` history, thread ids) no command can turn into a setting. It would also
    /// leak, since ios_closeSession() drops a session without freeing it.
    private nonisolated(unsafe) static let session: UnsafeRawPointer = {
        let name = Array("duskcode".utf8CString)
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: name.count)
        buffer.initialize(from: name, count: name.count)
        return UnsafeRawPointer(buffer)
    }()

    /// Commands change process-wide state (working directory, environment), so all
    /// instances share one queue and one baseline.
    private static let queue = DispatchQueue(label: "dev.duskcode.ios-system", qos: .userInitiated)
    /// The process state every request starts from; nil until the first request. Only
    /// touched on `queue`.
    private nonisolated(unsafe) static var baseline: ProcessBaseline?
    /// Where ios_kill() and ios_activePager() run (see `SessionThread`). Created by the
    /// first request, on `queue`, between its ios_switchSession and ios_setStreams.
    private static let sessionThread = SessionThread(name: "dev.duskcode.ios-system.session") {
        ios_switchSession(IOSSystemShell.session)
    }

    /// The terminal's size in cells, for the next typed line and the one running now.
    private nonisolated(unsafe) static var windowSize = (columns: 80, rows: 24)
    private static let sizeLock = NSLock()
    /// ios_system's own size for a new session, which every other request keeps.
    private static let defaultSize = (columns: 80, rows: 80)

    private let lock = NSLock()
    private var current: ShellRun?
    private var currentInput: ShellInput?
    /// ios_system's pid of the running line's dash; 0 when none.
    private var linePid: pid_t = 0
    /// Set once a command could not be stopped; from then on every request is refused.
    let taint: ShellTaint
    /// How long a stopped command may keep its thread before the shell gives it up.
    private let stuckAfter: DispatchTimeInterval
    /// Requests waiting for the queue. All instances share the queue, so all share this.
    private static let waiting = WaitingReplies()

    init(taint: ShellTaint = .shared, stuckAfter: DispatchTimeInterval = .seconds(5)) {
        self.taint = taint
        self.stuckAfter = stuckAfter
    }

    /// The terminal was resized. A typed line that runs now gets SIGWINCH and the new
    /// COLUMNS/LINES at once; a later one starts with them.
    func resize(columns: Int, rows: Int) {
        Self.sizeLock.withLock { Self.windowSize = (max(1, columns), max(1, rows)) }
        if lock.withLock({ currentInput }) != nil {
            ios_setWindowSize(Int32(clamping: columns), Int32(clamping: rows), Self.session)
        }
    }

    /// A program reads the tty instead of stdin now (less, more, ssh asking for a password).
    var pagerActive: Bool {
        lock.withLock { currentInput } != nil && Self.sessionThread.sync { ios_activePager() } != 0
    }

    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput {
        try Task.checkCancellation()
        // Checked before the queue too: the command that tainted the shell may still hold it.
        if taint.cause != nil { return Self.refused(events) }
        // A typed line's output goes to the screen only: no copy kept, no output limit, so an
        // editor or a long session is not stopped by what it draws.
        let reply = ShellReply(taint: taint, events: events)
        // Stops the questions of this request only (`SSHPromptBroker`).
        let prompts = SSHPromptBroker.Ticket()
        let run = ShellRun(limit: request.outputLimit, keeps: request.input == nil, events: events,
                           kill: { [weak self] in
                               let shell = self
                               // A client waiting for the user's answer would not see ios_kill().
                               SSHPromptBroker.shared.cancel(prompts)
                               Self.sessionThread.async {
                                   _ = ios_kill()
                                   shell?.stopLine()
                                   // Python commands ignore the thread cancel; they stop on this.
                                   PythonCommands.interrupt()
                               }
                           },
                           stuckAfter: stuckAfter,
                           onStuck: { [taint] run in Self.abandon(run, reply, taint) })
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ShellOutput, Error>) in
                reply.attach(continuation)
                Self.waiting.add(reply)
                Self.queue.async { [self] in
                    // Answered while it waited: the queue was stuck behind a command.
                    guard Self.waiting.remove(reply) else { return }
                    if run.reason == .cancelled {
                        reply.resume(.failure(CancellationError()))
                        return
                    }
                    if taint.cause != nil {
                        reply.resume(.success(Self.refused(events)))
                        return
                    }
                    lock.withLock {
                        current = run
                        currentInput = request.input
                    }
                    let output = execute(request, run, prompts)
                    lock.withLock {
                        current = nil
                        currentInput = nil
                        linePid = 0
                    }
                    reply.resume(run.reason == .cancelled ? .failure(CancellationError()) : .success(output))
                }
            }
        } onCancel: {
            run.stop(.cancelled)
        }
    }

    /// A stopped command kept its thread (`ShellRun`'s watchdog): it may never return, and
    /// the queue would wait behind it for good. The shell is tainted, the request is answered
    /// with what it printed so far, and so is every request of the same shell waiting for
    /// the queue. Whatever the queue does once the command returns, if ever, reaches no one.
    private static func abandon(_ run: ShellRun, _ reply: ShellReply, _ taint: ShellTaint) {
        run.note(ShellTaint.refusal)
        taint.taint(.commandAbandoned)
        reply.resume(run.reason == .cancelled ? .failure(CancellationError()) : .success(run.output(status: 0, elapsed: 0)))
        for queued in waiting.removeAll(sharing: taint) {
            queued.resume(.success(refused(queued.events)))
        }
    }

    func cancel() async {
        lock.withLock { current }?.stop(.cancelled)
    }

    func interrupt() {
        lock.withLock { current }?.interrupt()
    }

    /// A command can stop the process' state from being restored (`ShellTaint`): nothing
    /// runs, and the output says why.
    private static func refused(_ events: ShellEvents) -> ShellOutput {
        let notice = ShellTaint.refusal
        events(.output(Data(notice.utf8)))
        return ShellOutput(stdout: "", stderr: notice, text: notice, code: nil, elapsed: 0)
    }

    // MARK: On the queue

    private static func prepare() -> ProcessBaseline {
        if let baseline { return baseline }
        // Only the frameworks the app bundles; never load code from Documents.
        sideLoading = false
        // a-Shell's layout: APPDIR the bundle, HOME the app container, so that `pkg` and its
        // packages find ~/Documents/bin, ~/Documents/.pkg and ~/Library/man.
        initializeEnvironment()
        // Only perl.framework is bundled, not a-Shell's perlA, perlB…
        numPerlInterpreters = 1
        setLayout()
        PythonCommands.prepareEnvironment()
        let captured = ProcessBaseline.capture()
        baseline = captured
        return captured
    }

    private func execute(_ request: ShellRequest, _ run: ShellRun, _ prompts: SSHPromptBroker.Ticket) -> ShellOutput {
        let start = DispatchTime.now()
        Self.prepare().restore()
        if request.colors {
            // Undone by the restore after the request, like an `export`.
            setenv("CLICOLOR", "1", 1)
            setenv("CLICOLOR_FORCE", "1", 1)
            setenv("TERM", "xterm-256color", 1)
            setenv("COLORTERM", "truecolor", 1)
        }
        if request.input != nil {
            setenv("TERM", "xterm-256color", 1)
            setenv("COLORTERM", "truecolor", 1)
        }
        let home = Self.workspace
        let cwd = (request.cwd ?? home).standardizedFileURL

        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]
        guard pipe(&outPipe) == 0 else { return failure("pipe: \(String(cString: strerror(errno)))", start) }
        guard pipe(&errPipe) == 0 else {
            close(outPipe[0]); close(outPipe[1])
            return failure("pipe: \(String(cString: strerror(errno)))", start)
        }
        // A write after the readers gave up (OutputDrain) fails with EPIPE, not SIGPIPE.
        _ = fcntl(outPipe[1], F_SETNOSIGPIPE, 1)
        _ = fcntl(errPipe[1], F_SETNOSIGPIPE, 1)
        let readers = OutputDrain([(outPipe[0], .stdout), (errPipe[0], .stderr)], into: run)
        let pythonAbandoned = PythonCommands.abandoned()
        let keyboard = request.input?.open()
        guard let stdoutFile = fdopen(outPipe[1], "w"), let stderrFile = fdopen(errPipe[1], "w"),
              let stdinFile = keyboard?.stdin ?? fopen("/dev/null", "r") else {
            close(outPipe[1]); close(errPipe[1])
            request.input?.close()
            _ = readers.wait { nil }
            return failure("fdopen: \(String(cString: strerror(errno)))", start)
        }
        let ttyFile = keyboard?.tty ?? stdinFile
        setvbuf(stdoutFile, nil, _IONBF, 0)
        setvbuf(stderrFile, nil, _IONBF, 0)

        ios_switchSession(Self.session)
        _ = Self.sessionThread
        ios_setContext(Self.session)
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil
        ios_setStreams(stdinFile, stdoutFile, stderrFile)
        // The tty is where ssh reads a password and less its keys (ios_opentty).
        ios_settty(ttyFile)
        let size = keyboard == nil ? Self.defaultSize : Self.sizeLock.withLock { Self.windowSize }
        ios_setWindowSize(Int32(clamping: size.columns), Int32(clamping: size.rows), Self.session)
        if keyboard != nil {
            setenv("COLUMNS", String(size.columns), 1)
            setenv("LINES", String(size.rows), 1)
        }
        InteractiveMode.set(false)

        let deadline = ShellDeadline(seconds: max(1, request.timeout)) { run.stop(.timeout) }
        // Before the run can be stopped: a stop cancels the questions of this request, and
        // the time limit stands still while one is open.
        SSHPromptBroker.shared.begin(request.requester, ticket: prompts, deadline: deadline, command: request.command)
        run.begin()

        let (status, ended) = runLine(request.command, cwd: cwd, stderr: stderrFile)

        SSHPromptBroker.shared.end(prompts)
        run.end()
        // Closing the write ends lets the readers see EOF once everything is drained.
        fflush(stdoutFile)
        fflush(stderrFile)
        fclose(stdoutFile)
        fclose(stderrFile)
        if let input = request.input, keyboard != nil { input.close() } else { fclose(stdinFile) }
        ios_settty(nil)
        InteractiveMode.set(false)
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil
        finish(run, readers, pythonAbandoned: pythonAbandoned)
        deadline.cancel()
        FileManager.default.changeCurrentDirectoryPath(home.path(percentEncoded: false))
        // Also after the request: the app itself reads the environment and umask between
        // requests (NSTemporaryDirectory() follows TMPDIR, new files get the umask).
        Self.prepare().restore()

        var output = run.output(status: status, elapsed: Self.milliseconds(since: start))
        output.folder = WorkingFolder.relative(ended ?? cwd, in: home)
        return output
    }

    /// Runs `line` in dash, in `cwd`, on the streams set for the request. Returns its status
    /// and the folder dash ended in (`dashScript`), nil when the line did not say.
    private func runLine(_ line: String, cwd: URL, stderr: UnsafeMutablePointer<FILE>) -> (Int32, URL?) {
        let record = FileManager.default.temporaryDirectory.appending(path: "duskcode-cwd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: record) }
        guard let command = Self.dashCommand(["-c", Self.dashScript(line, recordingTo: record)]) else {
            fputs("sh: the line contains a character the shell cannot be given (NUL or 0x1E)\n", stderr)
            return (2, nil)
        }
        let path = cwd.path(percentEncoded: false)
        FileManager.default.changeCurrentDirectoryPath(path)
        ios_setDirectoryURL(cwd)
        // dash's `pwd` prints PWD as it is: no trailing slash, as a shell has it.
        setenv("PWD", path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path, 1)
        let leaks = DashRuntime.Leaks()
        let status = Self.runInDash(command) { pid in lock.withLock { linePid = pid } }
        leaks.close()
        let ended = try? String(contentsOf: record, encoding: .utf8)
        return (status, ended.map { URL(filePath: $0, directoryHint: .isDirectory) })
    }

    /// `dash ARG…` as ios_system reads it: each argument between record separators (0x1E),
    /// which ios_system passes on as written (no quote removal, no `$`, `~` or glob
    /// expansion), and with one in the line it reads no redirection or pipe either: dash
    /// alone parses the line. nil when an argument holds a separator or a NUL.
    static func dashCommand(_ arguments: [String]) -> String? {
        let separator = "\u{1E}"
        guard !arguments.contains(where: { $0.contains(separator) || $0.contains("\0") }) else { return nil }
        return (["dash"] + arguments.map { separator + $0 + separator }).joined(separator: " ")
    }

    /// Runs `command` (a `dashCommand`) through ios_system on the calling thread's streams and
    /// waits for it, as dash itself waits for the commands it starts. `started` gets the
    /// command's ios_system pid.
    static func runInDash(_ command: String, started: (pid_t) -> Void = { _ in }) -> Int32 {
        let pid = ios_fork()
        started(pid)
        var code = ios_system(command)
        fflush(thread_stdout)
        fflush(thread_stderr)
        ios_waitpid(pid)
        if code == 0 { code = ios_getCommandStatus() }
        // A shell's status is 0...255. More is a wait status passed on as is (ios_system's
        // `env` returns one for the command it ran): its exit status is the second byte.
        return code > 255 ? (code >> 8) & 0xFF : code
    }

    /// Stop, Ctrl-C or the time limit. ios_kill() reaches only a command ios_system started
    /// as the session's root, never one dash started. So every dash loaded unwinds as `return`
    /// would (`evalskip`, read on dash's own thread), and the commands the line started are
    /// cancelled, as ios_kill() cancels a root command. dash itself is never cancelled: it
    /// returns once its command has.
    private func stopLine() {
        let first = lock.withLock { linePid }
        guard first > 0 else { return }
        DashRuntime.skipRunningLines()
        let last = ios_currentPid()
        guard last > first else { return }
        for pid in (first + 1)...last {
            guard let thread = ios_getThreadId(pid), Int(bitPattern: thread) > 0 else { continue }
            pthread_cancel(thread)
        }
    }

    /// Whether the command running now can ask the user anything: its tty (`ios_settty`,
    /// where ssh reads a password) is the terminal's keyboard, not /dev/null.
    static func commandHasTerminal() -> Bool {
        var tty = stat()
        var null = stat()
        let fd = ios_gettty()
        guard fd >= 0, fstat(fd, &tty) == 0 else { return false }
        guard stat("/dev/null", &null) == 0 else { return true }
        return (tty.st_mode & S_IFMT) != S_IFCHR || tty.st_rdev != null.st_rdev
    }

    /// Waits for the output, and taints the shell when part of the line could not be stopped.
    /// Something in the process may still hold a write end; the time limit stays armed
    /// meanwhile, so the wait ends at most `drainGrace` after a stop (or after the commands,
    /// if they ended later).
    private func finish(_ run: ShellRun, _ readers: OutputDrain, pythonAbandoned: Int) {
        let ended = DispatchTime.now()
        let drained = readers.wait {
            run.stoppedAt.map { max($0, ended) + Self.drainGrace }
        }
        let cause: ShellTaint.Cause? = !drained ? .outputAbandoned
            : PythonCommands.leftRunning(since: pythonAbandoned, stopped: max(run.stoppedAt ?? ended, ended),
                                         grace: Self.drainGrace) ? .pythonAbandoned : nil
        guard let cause else { return }
        if cause == .outputAbandoned { run.note(ShellTaint.outputAbandoned) }
        run.note(ShellTaint.refusal)
        taint.taint(cause)
    }

    /// How long the output may stay open after a stop.
    private static let drainGrace = DispatchTimeInterval.seconds(2)

    private func failure(_ message: String, _ start: DispatchTime) -> ShellOutput {
        ShellOutput(stdout: "", stderr: message, text: uiString("execution_error", table: .terminal, message), code: nil,
                    elapsed: Self.milliseconds(since: start))
    }
}

/// `sh -c …`. ios_system gives `sh FILE` to dash but runs `sh -c` with its own small sh
/// (`sh_main`); commandDictionary.plist points `sh` here instead, so every sh is dash.
@_cdecl("dusk_sh_main")
public func duskShMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    let arguments = (1..<max(1, Int(argc))).compactMap { argv?[$0].map { String(cString: $0) } }
    guard let command = IOSSystemShell.dashCommand(arguments) else {
        fputs("sh: an argument holds a character the shell cannot be given (NUL or 0x1E)\n", thread_stderr)
        return 2
    }
    return IOSSystemShell.runInDash(command)
}
