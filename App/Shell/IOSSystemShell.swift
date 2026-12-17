// The built-in environment: ios_system in-process (`import IOSSystem`) with dash, a-Shell's
// shell. Every line runs as `dash -c LINE` through ios_system: lists, pipes, `$()`, functions,
// `if`/`for`, scripts with positional parameters; dash starts each command through ios_system
// again. Every `sh` is dash too, `sh -c` included (scripts/native/patches/ios_system-*-sh-is-dash
// .patch). Requests take turns on one serial queue; a line typed at the terminal runs on the
// queue itself, in the app's session, and reads the keyboard (`ShellInput`). Any other line
// runs on a thread and in a session of its own (`ShellLine`) while its request waits on the
// queue, so the user can send it to the background (`detach`); a background job starts the
// same way without the queue (`background`). Output goes through pipes drained on other
// threads (`OutputDrain`); stop and time limit cancel the line's commands (`stopLine`). stdin
// and the tty are /dev/null except for a typed line. The UI keeps the folder a line ended in.
//
// One request must not change what later ones do: before and after each, the environment,
// umask and C locale return to the state captured after setup (`ProcessBaseline`). PATH is
// the app's bin (`pkg`, an empty file per listed command), then ~/Library/bin and
// ~/Documents/bin for pkg's commands; a command of the app always wins over a file of the same
// name, and the working folder is never searched. `alias` is not listed: ios_system keeps
// aliases for the whole process. What stays shared (working directory, environment, signal
// handlers, descriptors, files) is in Packages/IOSSystem/NATIVE.md. A command that cannot be
// stopped (its thread still runs 5 s after a stop, `ShellRun`'s watchdog) taints the shell
// until the app restarts (`ShellTaint`).
import DuskCore
import DuskShell
import Foundation
@preconcurrency import IOSSystem
import os

final class IOSSystemShell: Shell, @unchecked Sendable {
    /// The session of typed lines, for the lifetime of the process: aliases are process-wide in
    /// ios_system, and ios_closeSession() drops a session without freeing it.
    private static let session: SessionID = {
        let name = Array("duskcode".utf8CString)
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: name.count)
        buffer.initialize(from: name, count: name.count)
        return SessionID(pointer: UnsafeRawPointer(buffer))
    }()

    /// Requests change process-wide state (working directory, environment), so all instances
    /// share one queue and one baseline.
    private static let queue = DispatchQueue(label: "dev.duskcode.ios-system", qos: .userInitiated)
    /// The process state every request starts from; nil until set up. Only touched on `queue`.
    private nonisolated(unsafe) static var baseline: ProcessBaseline?
    private static let prepared = OSAllocatedUnfairLock(initialState: false)
    /// Where ios_kill() and ios_activePager() run for typed lines (see `SessionThread`).
    /// Created on `queue` once the session exists.
    private static let sessionThread = SessionThread(name: "dev.duskcode.ios-system.session") {
        ios_switchSession(IOSSystemShell.session.pointer)
    }

    /// The terminal's size in cells, for the next typed line and the one running now.
    private nonisolated(unsafe) static var windowSize = (columns: 80, rows: 24)
    private static let sizeLock = NSLock()
    /// ios_system's own size for a new session, which every other request keeps.
    private static let defaultSize = (columns: 80, rows: 80)
    /// ios_system's pid slots (libc_replacement.c, IOS_PID_SLOTS).
    private static let pidSlots: pid_t = 256

    private let lock = NSLock()
    private var current: ShellRun?
    private var currentInput: ShellInput?
    /// The model's line running now, which `detach` can send to the background.
    private var currentLine: ShellLine?
    /// Set once a command could not be stopped; from then on every request is refused.
    let taint: ShellTaint
    /// How long a stopped command may keep its thread before the shell gives it up.
    let stuckAfter: DispatchTimeInterval
    /// Requests waiting for the queue. All instances share the queue, so all share this.
    static let waiting = WaitingReplies()

    init(taint: ShellTaint = .shared, stuckAfter: DispatchTimeInterval = .seconds(5)) {
        self.taint = taint
        self.stuckAfter = stuckAfter
    }

    /// The terminal was resized. A typed line that runs now gets SIGWINCH and the new
    /// COLUMNS/LINES at once; a later one starts with them.
    func resize(columns: Int, rows: Int) {
        Self.sizeLock.withLock { Self.windowSize = (max(1, columns), max(1, rows)) }
        if lock.withLock({ currentInput }) != nil {
            ios_setWindowSize(Int32(clamping: columns), Int32(clamping: rows), Self.session.pointer)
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
        let typed = request.input != nil
        let context = typed ? Self.session : ShellLine.borrow()
        let reply = ShellReply(taint: taint, events: events)
        // A typed line's output goes to the screen only: no copy kept, no output limit, so an
        // editor or a long session is not stopped by what it draws.
        let run = ShellRun(limit: request.outputLimit, keeps: !typed, events: events,
                           kill: Self.kill(context, typed: typed), stuckAfter: stuckAfter,
                           onStuck: { [taint, weak self] run in
                               Self.abandon(run, reply, taint)
                               self?.lock.withLock { self?.currentLine }?.abandon()
                           })
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ShellOutput, Error>) in
                reply.attach(continuation)
                Self.waiting.add(reply)
                Self.queue.async { [self] in
                    // Answered while it waited: the queue was stuck behind a command.
                    guard Self.waiting.remove(reply) else { return }
                    guard run.reason != .cancelled, taint.cause == nil else {
                        if !typed { ShellLine.giveBack(context) }
                        reply.resume(run.reason == .cancelled ? .failure(CancellationError()) : .success(Self.refused(events)))
                        return
                    }
                    let output = typed ? runTyped(request, run) : runLine(request, run, context)
                    reply.resume(run.reason == .cancelled ? .failure(CancellationError())
                        : output.map(Result.success) ?? .failure(ShellDetached()))
                }
            }
        } onCancel: {
            run.stop(.cancelled)
        }
    }

    func cancel() async {
        lock.withLock { current }?.stop(.cancelled)
    }

    func interrupt() {
        lock.withLock { current }?.interrupt()
    }

    func detach() -> (any BackgroundLine)? {
        // From here on Stop and Ctrl-C no longer reach it: it is not the foreground's.
        let line: ShellLine? = lock.withLock {
            guard let line = currentLine, line.detach() else { return nil }
            currentLine = nil
            current = nil
            return line
        }
        line?.limit(seconds: JobBook.adoptedSeconds)
        return line
    }

    /// A background job: its own thread and session from the start, beside the queue.
    func background(_ request: ShellRequest) throws -> any BackgroundLine {
        if taint.cause != nil { throw ShellFailure(message: ShellTaint.refusal) }
        Self.prepareOnce()
        let context = ShellLine.borrow()
        let line = ShellLine(session: context, background: true)
        let run = ShellRun(limit: request.outputLimit, kill: Self.kill(context, typed: false), stuckAfter: stuckAfter,
                           onStuck: { [taint] run in
                               run.note(ShellTaint.refusal)
                               taint.taint(.commandAbandoned)
                               line.abandon()
                           })
        line.limit(seconds: request.timeout)
        line.start(run) { [self] run in body(request, run, context: context) }
        return line
    }

    /// What stops a line: its commands are cancelled (`stopLine`), and ios_kill() reaches a
    /// typed line's program with its SIGINT handler. Python commands ignore the thread cancel
    /// and stop on an interrupt, which reaches every running Python command (python3_ios.c).
    private static func kill(_ context: SessionID, typed: Bool) -> @Sendable () -> Void {
        if !typed {
            return {
                stopLine(context)
                PythonCommands.interrupt()
            }
        }
        return {
            Self.sessionThread.async {
                _ = ios_kill()
                stopLine(context)
                PythonCommands.interrupt()
            }
        }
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
        // ios_system's session list must exist before lines switch sessions on other threads.
        ios_switchSession(Self.session.pointer)
        _ = Self.sessionThread
        prepared.withLock { $0 = true }
        return captured
    }

    /// Set up from outside the queue, once: a job may come before any request.
    private static func prepareOnce() {
        if !prepared.withLock({ $0 }) { queue.sync { _ = prepare() } }
    }

    /// Before a request: the baseline, and the colour variables of the user's own runs.
    private static func begin(_ request: ShellRequest) {
        prepare().restore()
        if request.colors {
            // Undone by the restore after the request, like an `export`.
            setenv("CLICOLOR", "1", 1)
            setenv("CLICOLOR_FORCE", "1", 1)
        }
        if request.colors || request.input != nil {
            setenv("TERM", "xterm-256color", 1)
            setenv("COLORTERM", "truecolor", 1)
        }
    }

    /// After a request: the baseline again, since the app reads the environment and umask
    /// between requests (NSTemporaryDirectory() follows TMPDIR), and the folder of a line still
    /// running in the background, else the workspace: the working directory is the process'.
    private static func end() {
        let folder = ShellLine.backgroundSession.flatMap { ios_getLogicalPWD($0.pointer) } ?? workspace.path(percentEncoded: false)
        FileManager.default.changeCurrentDirectoryPath(folder)
        prepare().restore()
    }

    private func runTyped(_ request: ShellRequest, _ run: ShellRun) -> ShellOutput? {
        Self.begin(request)
        lock.withLock {
            current = run
            currentInput = request.input
        }
        InteractiveMode.set(false)
        let output = body(request, run, context: Self.session)
        InteractiveMode.set(false)
        lock.withLock {
            current = nil
            currentInput = nil
        }
        Self.end()
        return output
    }

    /// The model's line (or a code block's) on its own thread; the queue waits for its end, or
    /// for the user to send it to the background.
    private func runLine(_ request: ShellRequest, _ run: ShellRun, _ context: SessionID) -> ShellOutput? {
        Self.begin(request)
        let line = ShellLine(session: context, background: false)
        lock.withLock {
            current = run
            currentLine = line
        }
        line.limit(seconds: request.timeout)
        line.start(run) { [self] run in body(request, run, context: context) }
        let output = line.wait()
        lock.withLock {
            current = nil
            currentLine = nil
        }
        Self.end()
        return output
    }

    // MARK: On the line's thread

    /// One line on the calling thread, in session `context`: streams, `dash -c`, the drained
    /// output.
    private func body(_ request: ShellRequest, _ run: ShellRun, context: SessionID) -> ShellOutput {
        let start = DispatchTime.now()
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
        setvbuf(stdoutFile, nil, _IONBF, 0)
        setvbuf(stderrFile, nil, _IONBF, 0)

        ios_switchSession(context.pointer)
        ios_setContext(context.pointer)
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil
        ios_setStreams(stdinFile, stdoutFile, stderrFile)
        // The tty is where ssh reads a password and less its keys (ios_opentty).
        ios_settty(keyboard?.tty ?? stdinFile)
        let size = keyboard == nil ? Self.defaultSize : Self.sizeLock.withLock { Self.windowSize }
        ios_setWindowSize(Int32(clamping: size.columns), Int32(clamping: size.rows), context.pointer)
        if keyboard != nil {
            setenv("COLUMNS", String(size.columns), 1)
            setenv("LINES", String(size.rows), 1)
        }
        run.begin()

        let (status, ended) = runLine(request.command, cwd: cwd, stderr: stderrFile)

        run.commandReturned()
        // Closing the write ends lets the readers see EOF once everything is drained. A
        // stopped command's cancelled thread may hold a stream's lock: the watchdog stays
        // armed until the streams are closed, so a close that never returns taints the shell
        // and answers the request (`abandon`) instead of hanging it.
        fflush(stdoutFile)
        fflush(stderrFile)
        fclose(stdoutFile)
        fclose(stderrFile)
        run.end()
        if let input = request.input, keyboard != nil { input.close() } else { fclose(stdinFile) }
        ios_settty(nil)
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil
        finish(run, readers, pythonAbandoned: pythonAbandoned, onLine: keyboard == nil)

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
        let status = Self.runInDash(command)
        let ended = try? String(contentsOf: record, encoding: .utf8)
        return (status, ended.map { URL(filePath: $0, directoryHint: .isDirectory) })
    }

    /// Runs `command` (a `dashCommand`) through ios_system on the calling thread's streams and
    /// waits for it, as dash itself waits for the commands it starts.
    static func runInDash(_ command: String) -> Int32 {
        let pid = ios_fork()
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
    /// as the session's root, never one dash started. So every live command that took its pid
    /// in the line's session is cancelled (`ios_pidContext`), as ios_kill() cancels a root
    /// command; another line's commands are left alone. dash_iOS is made for it (a
    /// cancellation point at each command, so a loop of builtins ends too, and a cleanup that
    /// waits for the command it started).
    private static func stopLine(_ context: SessionID) {
        for pid in 1..<pidSlots where ios_pidContext(pid) == context.pointer {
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
}
