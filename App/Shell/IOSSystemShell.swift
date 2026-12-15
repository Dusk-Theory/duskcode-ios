// The built-in environment: ios_system in-process (`import IOSSystem`).
// One serial queue, cwd set before every command (it is process-global), stdin /dev/null,
// stdout/stderr through pipes drained on other threads, exit code from ios_system() or
// ios_getCommandStatus(), timeout and stop through ios_kill(), `sideLoading = false`.
// ios_system has no shell, so the list operators and a few builtins come from
// `ShellScript`; see there.
//
// Every command runs in the app process, so one request must not change what later ones
// do. Before and after each request the environment, umask and C locale go back to the
// state captured after setup (`ProcessBaseline`): an `export` lasts for its own request
// only. PATH is empty, so only commands of `commandDictionary.plist` run, never a file
// planted in Documents or Library. `alias` is not listed: ios_system keeps aliases for the
// whole process. What stays shared between requests (the ios_system session, signal
// handlers, open descriptors, files) is listed in Packages/IOSSystem/NATIVE.md.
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

    private let lock = NSLock()
    private var current: ShellRun?

    func run(_ request: ShellRequest, events: @escaping ShellEvents) async throws -> ShellOutput {
        try Task.checkCancellation()
        let run = ShellRun(limit: request.outputLimit, events: events)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ShellOutput, Error>) in
                Self.queue.async { [self] in
                    if run.reason == .cancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    lock.withLock { current = run }
                    let output = execute(request, run)
                    lock.withLock { current = nil }
                    if run.reason == .cancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: output)
                    }
                }
            }
        } onCancel: {
            run.stop(.cancelled)
        }
    }

    func cancel() async {
        lock.withLock { current }?.stop(.cancelled)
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
        }
        let home = Self.workspace
        var cwd = (request.cwd ?? home).standardizedFileURL

        // Pipes, each drained on its own thread so a full 64 KiB pipe never blocks the
        // command while we wait for it.
        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]
        guard pipe(&outPipe) == 0 else { return failure("pipe: \(String(cString: strerror(errno)))", start) }
        guard pipe(&errPipe) == 0 else {
            close(outPipe[0]); close(outPipe[1])
            return failure("pipe: \(String(cString: strerror(errno)))", start)
        }
        let readers = DispatchGroup()
        for (fd, stream) in [(outPipe[0], ShellRun.Stream.stdout), (errPipe[0], ShellRun.Stream.stderr)] {
            readers.enter()
            Thread.detachNewThread {
                var buffer = [UInt8](repeating: 0, count: 16384)
                while true {
                    let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                    if count > 0 {
                        run.append(Data(buffer[0..<count]), to: stream)
                    } else if count < 0, errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
                close(fd)
                readers.leave()
            }
        }
        guard let stdoutFile = fdopen(outPipe[1], "w"), let stderrFile = fdopen(errPipe[1], "w"),
              let stdinFile = fopen("/dev/null", "r") else {
            close(outPipe[1]); close(errPipe[1])
            readers.wait()
            return failure("fdopen: \(String(cString: strerror(errno)))", start)
        }
        setvbuf(stdoutFile, nil, _IONBF, 0)
        setvbuf(stderrFile, nil, _IONBF, 0)

        ios_switchSession(Self.session)
        ios_setContext(Self.session)
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil
        ios_setStreams(stdinFile, stdoutFile, stderrFile)

        let timer = DispatchWorkItem { run.stop(.timeout) }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(max(1, request.timeout)), execute: timer)
        run.begin()

        var status: Int32 = 0
        for step in ShellScript.steps(request.command) {
            if run.reason != nil { break }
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
        timer.cancel()
        // Closing the write ends lets the readers see EOF once everything is drained.
        fflush(stdoutFile)
        fflush(stderrFile)
        fclose(stdoutFile)
        fclose(stderrFile)
        fclose(stdinFile)
        thread_stdin = nil
        thread_stdout = nil
        thread_stderr = nil
        readers.wait()
        FileManager.default.changeCurrentDirectoryPath(home.path(percentEncoded: false))
        // Also after the request: the app itself reads the environment and umask between
        // requests (NSTemporaryDirectory() follows TMPDIR, new files get the umask).
        Self.prepare().restore()

        var output = run.output(status: status, elapsed: Self.milliseconds(since: start))
        output.folder = WorkingFolder.relative(cwd, in: home)
        return output
    }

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

/// One command in flight: its output, why it was stopped, and the kill switch.
final class ShellRun: @unchecked Sendable {
    enum Stream { case stdout, stderr }
    enum Reason { case cancelled, timeout, capped }

    private let lock = NSLock()
    private let limit: Int
    private let events: ShellEvents
    private var stdout = Data()
    private var stderr = Data()
    private var merged = Data()
    private var capped: String?
    private var active = false
    private var killer: DispatchSourceTimer?
    private var _reason: Reason?

    init(limit: Int, events: @escaping ShellEvents = { _ in }) {
        self.limit = limit
        self.events = events
    }

    var reason: Reason? { lock.withLock { _reason } }

    func begin() {
        lock.withLock {
            active = true
            if _reason != nil { startKilling() }
        }
    }

    func end() {
        lock.withLock {
            active = false
            killer?.cancel()
            killer = nil
        }
    }

    /// Stop with `reason` unless already stopped. While a command runs, ios_kill() is
    /// repeated every half second: a kill that lands between two commands of a list, or
    /// before a pipeline has started, would otherwise be lost.
    func stop(_ reason: Reason) {
        lock.withLock {
            guard _reason == nil else { return }
            _reason = reason
            if active { startKilling() }
        }
    }

    private func startKilling() {
        guard killer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now(), repeating: .milliseconds(500))
        timer.setEventHandler {
            _ = ios_kill()
            PythonCommands.interrupt()
        }
        timer.resume()
        killer = timer
    }

    func append(_ data: Data, to stream: Stream) {
        var overflow = false
        let kept: Bool = lock.withLock {
            guard capped == nil else { return false }
            if stream == .stdout { stdout.append(data) } else { stderr.append(data) }
            merged.append(data)
            // Characters, as on Android; bytes are a cheap lower bound to check first.
            if merged.count > limit {
                let text = String(decoding: merged, as: UTF8.self)
                if text.count > limit {
                    capped = String(text.prefix(limit))
                    overflow = true
                }
            }
            return true
        }
        if kept { events(.output(data)) }
        if overflow { stop(.capped) }
    }

    func output(status: Int32, elapsed: Int64) -> ShellOutput {
        lock.withLock {
            let out = String(decoding: stdout, as: UTF8.self)
            let err = String(decoding: stderr, as: UTF8.self)
            let text = String(decoding: merged, as: UTF8.self)
            switch _reason {
            case .timeout:
                return ShellOutput(stdout: out, stderr: err, text: uiString("timed_out", table: .terminal, text), code: nil, elapsed: elapsed)
            case .capped:
                return ShellOutput(stdout: out, stderr: err, text: uiString("output_capped", table: .terminal, capped ?? text),
                                   code: nil, elapsed: elapsed)
            case .cancelled, .none:
                return ShellOutput(stdout: out, stderr: err, text: text, code: status, elapsed: elapsed)
            }
        }
    }
}
