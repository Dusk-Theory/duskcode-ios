// The built-in environment: ios_system in-process (`import IOSSystem`).
// One serial queue, cwd set before every command (it is process-global), stdout/stderr
// through pipes drained on other threads (`OutputDrain`), exit code from ios_system() or
// ios_getCommandStatus(), timeout and stop through ios_kill(), `sideLoading = false`. stdin
// and the tty are /dev/null, except for a line the user typed at the terminal prompt: that
// one reads the terminal's keyboard (`ShellInput`) and sees the terminal's size.
// ios_system has no shell, so the list operators and a few builtins come from
// `ShellScript`; see there.
//
// Every command runs in the app process, so one request must not change what later ones
// do. Before and after each request the environment, umask and C locale go back to the
// state captured after setup (`ProcessBaseline`): an `export` lasts for its own request
// only. PATH is empty, so only commands of `commandDictionary.plist` run, never a file
// planted in Documents or Library. `alias` is not listed: ios_system keeps aliases for the
// whole process. What stays shared between requests (the ios_system session, signal
// handlers, open descriptors, files) is listed in Packages/IOSSystem/NATIVE.md. A command
// that cannot be stopped would undo all of that from the background: after one, the shell
// refuses every command until the app restarts (`ShellTaint`). A stopped command whose
// thread has not returned 5 s later is one (`ShellRun`'s watchdog): its request is answered
// then, so the queue never hangs unseen.
import Foundation
import IOSSystem

final class IOSSystemShell: Shell, @unchecked Sendable {
    /// Documents/workspace: HOME of the built-in shell and the root of its projects. It is
    /// visible in Files, so the user reaches the same folders there.
    static var workspace: URL {
        URL.documentsDirectory.appending(path: "workspace", directoryHint: .isDirectory)
    }

    /// Every command the shell runs: `commandDictionary.plist` and the builtins (completion).
    static let commands: Set<String> = {
        let url = Bundle.main.url(forResource: "commandDictionary", withExtension: "plist")
        let names = url.flatMap { NSDictionary(contentsOf: $0) as? [String: Any] }.map { Set($0.keys) } ?? []
        return names.union(Builtins.names)
    }()

    /// Variables that ios_system's initializeEnvironment() points at Documents or Library, for
    /// a-Shell's layout. Every command and the Files app can write there, so a planted file
    /// would decide what curl trusts (a CA file in SSL_CERT_FILE, SSL_CERT_DIR or
    /// CURL_CA_BUNDLE replaces the iOS trust store), which config and known_hosts it reads
    /// (CURL_HOME, XDG_CONFIG_HOME, SSH_HOME, CURLOPT_SSH_KNOWNHOSTS) and which locale data
    /// libc parses (PATH_LOCALE). Without them curl verifies against the iOS trust store and
    /// finds `.ssh/known_hosts` under HOME, the workspace, and libc uses the system locales.
    /// They are left out of the baseline, so an `export` cannot carry one over either.
    private static let documentsOverrides = [
        "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE", "CURL_HOME", "XDG_CONFIG_HOME",
        "SSH_HOME", "CURLOPT_SSH_KNOWNHOSTS", "PATH_LOCALE",
    ]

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
        let run = ShellRun(limit: request.outputLimit, keeps: request.input == nil, events: events,
                           kill: {
                               Self.sessionThread.async {
                                   _ = ios_kill()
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
                    let output = execute(request, run)
                    lock.withLock {
                        current = nil
                        currentInput = nil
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
        initializeEnvironment()
        let home = Self.workspace.path(percentEncoded: false)
        try? FileManager.default.createDirectory(at: Self.workspace, withIntermediateDirectories: true)
        setenv("HOME", home, 1)
        setenv("TMPDIR", FileManager.default.temporaryDirectory.path(percentEncoded: false), 1)
        setenv("LC_CTYPE", "UTF-8", 1)
        for name in Self.documentsOverrides { unsetenv(name) }
        PythonCommands.prepareEnvironment()
        // vim's runtime and the terminal descriptions curses reads come from the app bundle
        // (scripts/build-native.sh, Frameworks/share), which no command can write to.
        let share = Bundle.main.bundleURL.appending(path: "share", directoryHint: .isDirectory)
        let runtime = share.appending(path: "vim", directoryHint: .isDirectory).path(percentEncoded: false)
        setenv("VIM", runtime, 1)
        setenv("VIMRUNTIME", runtime, 1)
        setenv("TERMINFO", share.appending(path: "terminfo", directoryHint: .isDirectory).path(percentEncoded: false), 1)
        // initializeEnvironment() puts Documents/bin and Library/bin first in PATH, and
        // ios_system runs a file it finds in PATH in place of the listed command of that name
        // (a "#! awk -f" script named `ls`). With any existing folder in PATH it also runs a
        // file of that name in the working directory. Listed commands are found by name, not
        // through PATH, and the app bundle has no bin folder: PATH stays empty. ios_system
        // reads PATH with getenv() and needs it set.
        setenv("PATH", "", 1)
        let captured = ProcessBaseline.capture()
        baseline = captured
        return captured
    }

    private func execute(_ request: ShellRequest, _ run: ShellRun) -> ShellOutput {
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
        var cwd = (request.cwd ?? home).standardizedFileURL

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

        let timer = DispatchWorkItem { run.stop(.timeout) }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(max(1, request.timeout)), execute: timer)
        run.begin()

        var status: Int32 = 0
        for step in ShellScript.steps(request.command) {
            if run.reason != nil || run.interrupted { break }
            if step.join == .and && status != 0 { continue }
            if step.join == .or && status == 0 { continue }
            let homePath = home.path(percentEncoded: false)
            let words = ShellScript.words(step.text, home: homePath, pwd: cwd.path(percentEncoded: false), status: status)
            if let name = words.first?.text, words.first?.bare == true, Builtins.names.contains(name),
               !ShellScript.hasPipe(step.text), let parsed = Builtins.redirections(words) {
                let result = Builtins.run(parsed.args, cwd: cwd, home: home, last: status)
                write(result.stdout, to: parsed.redirect.out, cwd: cwd, stdout: stdoutFile, stderr: stderrFile)
                write(result.stderr, to: parsed.redirect.err, cwd: cwd, stdout: stdoutFile, stderr: stderrFile)
                status = result.status
                if let next = result.cwd { cwd = next }
                if result.exit { break }
                continue
            }
            // The working directory is process-global: set it again before each command.
            FileManager.default.changeCurrentDirectoryPath(cwd.path(percentEncoded: false))
            ios_setDirectoryURL(cwd)
            setenv("PWD", cwd.path(percentEncoded: false), 1)
            thread_stdin = stdinFile
            thread_stdout = stdoutFile
            thread_stderr = stderrFile
            let pid = ios_fork()
            var code = ios_system(step.text)
            fflush(stdoutFile)
            fflush(stderrFile)
            ios_waitpid(pid)
            if code == 0 { code = ios_getCommandStatus() }
            status = code
        }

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
        timer.cancel()
        FileManager.default.changeCurrentDirectoryPath(home.path(percentEncoded: false))
        // Also after the request: the app itself reads the environment and umask between
        // requests (NSTemporaryDirectory() follows TMPDIR, new files get the umask).
        Self.prepare().restore()

        var output = run.output(status: status, elapsed: Self.milliseconds(since: start))
        output.folder = WorkingFolder.relative(cwd, in: home)
        return output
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

    private func write(_ text: String, to target: BuiltinRedirect.Target, cwd: URL,
                       stdout: UnsafeMutablePointer<FILE>, stderr: UnsafeMutablePointer<FILE>) {
        guard !text.isEmpty else { return }
        switch target {
        case .stdout: fputs(text, stdout)
        case .stderr: fputs(text, stderr)
        case let .file(path, append):
            let url = path.hasPrefix("/") ? URL(filePath: path) : cwd.appending(path: path)
            guard let file = fopen(url.path(percentEncoded: false), append ? "a" : "w") else {
                fputs("\(path): \(String(cString: strerror(errno)))\n", stderr)
                return
            }
            fputs(text, file)
            fclose(file)
        }
    }

    private func failure(_ message: String, _ start: DispatchTime) -> ShellOutput {
        ShellOutput(stdout: "", stderr: message, text: uiString("execution_error", table: .terminal, message), code: nil,
                    elapsed: Self.milliseconds(since: start))
    }

    static func milliseconds(since start: DispatchTime) -> Int64 {
        Int64((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    }
}
