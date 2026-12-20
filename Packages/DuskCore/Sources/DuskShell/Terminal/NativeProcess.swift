import Darwin
import Foundation

/// A single, OS-authorized child process. No process-wide chdir, environment edits or privilege changes.
public final class NativeProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var child: pid_t = 0
    private var terminal: Int32 = -1
    private var stopped = false

    public init() {}

    public var interactive: Bool { lock.withLock { terminal >= 0 } }

    public func stop() {
        lock.withLock {
            stopped = true
            if child > 0 { signalGroup(SIGKILL) }
        }
    }

    public func interrupt() {
        lock.withLock {
            guard child > 0 else { return }
            signalGroup(SIGINT)
            // Non-interactive sh can defer SIGINT while replacing itself with the next
            // executable. Only retry for the same, still-running non-PTY job. Editors and
            // REPLs intentionally handle a single interrupt without exiting.
            guard terminal < 0 else { return }
            let target = child
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    if self.child == target && !self.stopped { self.signalGroup(SIGINT) }
                }
            }
        }
    }

    private func signalGroup(_ signal: Int32) {
        if kill(-child, signal) != 0 { _ = kill(child, signal) }
    }

    public func resize(columns: Int, rows: Int) {
        lock.withLock {
            guard terminal >= 0 else { return }
            var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
            _ = ioctl(terminal, TIOCSWINSZ, &size)
            if child > 0 { signalGroup(SIGWINCH) }
        }
    }

    public struct Result: Sendable {
        public let status: Int32
        public let directory: URL?
    }

    /// Synchronous, for a dedicated shell thread. A terminal is optional on guest runtimes.
    public func run(executable: String, command: String, cwd: URL, environment: [String: String],
                    input: Int32? = nil, timeout: Int, output: (Data, Bool) -> Void) throws -> Result {
        guard !command.utf8.contains(0), executable.hasPrefix("/") else { throw POSIXError(.EINVAL) }
        let io = try Descriptors(input: input)
        defer { io.closeAll() }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        // The app or its worker queue may ignore or block terminal signals.
        // Set defaults only in the child, never in the app.
        var mask = sigset_t()
        var defaults = sigset_t()
        sigemptyset(&mask)
        sigemptyset(&defaults)
        for signal in [SIGINT, SIGTERM, SIGQUIT, SIGPIPE, SIGHUP] { sigaddset(&defaults, signal) }
        try check(posix_spawnattr_setsigmask(&attributes, &mask))
        try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
        for (index, descriptor) in io.standard.enumerated() {
            try check(posix_spawn_file_actions_adddup2(&actions, descriptor, Int32(index)))
        }
        // A private, unlinked descriptor carries the final directory. Never parse control
        // markers out of command output or reopen a path the command might have replaced.
        let record = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fd = open(record.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard unlink(record.path) == 0 else { throw POSIXError(.EIO) }
        try check(posix_spawn_file_actions_adddup2(&actions, fd, 9))
        let script = """
        CDPATH='' cd "$1" || exit 125
        shift
        trap 'printf %s "$PWD" >&9' EXIT
        """ + "\n" + command
        var args = [executable, "-c", script, executable, cwd.path].map { strdup($0) } + [nil]
        var env = environment.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { for item in args + env { free(item) } }
        guard !args.dropLast().contains(nil), !env.dropLast().contains(nil) else { throw POSIXError(.ENOMEM) }
        let pid = try lock.withLock {
            guard !stopped else { throw CancellationError() }
            var pid: pid_t = 0
            try check(posix_spawn(&pid, executable, &actions, &attributes, &args, &env))
            guard pid > 0 else { throw POSIXError(.ECHILD) }
            child = pid
            terminal = io.master
            return pid
        }
        io.closeWriters()
        if io.master >= 0 {
            resize(columns: Int(environment["COLUMNS"] ?? "") ?? 80, rows: Int(environment["LINES"] ?? "") ?? 24)
        }
        let deadline = DispatchTime.now() + .seconds(max(1, timeout))
        var status: Int32 = 0
        var expired = false
        while true {
            io.pump(output)
            let waited = lock.withLock {
                let ended = waitpid(pid, &status, WNOHANG)
                if ended == 0 || (ended < 0 && errno == EINTR) { return Int32(0) }
                child = 0
                terminal = -1
                return ended
            }
            if waited < 0 { throw POSIXError(.ECHILD) }
            if waited == pid { break }
            if !expired && DispatchTime.now() >= deadline { expired = true; stop() }
        }
        io.drain(output)
        if expired { throw POSIXError(.ETIMEDOUT) }
        let signal = status & 127
        let code = signal == 0 ? (status >> 8) & 255 : 128 + signal
        var directory: URL?
        var path = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = pread(fd, &path, path.count, 0)
        if count > 0, count < path.count, let text = String(bytes: path.prefix(count), encoding: .utf8),
           text.hasPrefix("/"), !text.utf8.contains(0) { directory = URL(fileURLWithPath: text) }
        return Result(status: code, directory: directory)
    }

    private func check(_ error: Int32) throws {
        if error != 0 { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
    }
}

private final class Descriptors {
    private var readers: [Int32] = []
    private var writers: [Int32] = []
    private var keyboard: Int32 = -1
    private var pending = Data()
    private(set) var standard: [Int32] = []
    private(set) var master: Int32 = -1
    private var buffer = [UInt8](repeating: 0, count: 16384)

    init(input: Int32?) throws {
        var slave: Int32 = -1
        if let input, openpty(&master, &slave, nil, nil, nil) == 0 {
            keyboard = input
            readers = [master]
            writers = [slave]
            standard = [slave, slave, slave]
        } else {
            master = -1
            if let input { standard = [input] } else {
                let fd = open("/dev/null", O_RDONLY)
                guard fd >= 0 else { throw POSIXError(.EBADF) }
                writers.append(fd)
                standard = [fd]
            }
            for _ in 0..<2 {
                var ends = [Int32](repeating: -1, count: 2)
                guard pipe(&ends) == 0 else { closeAll(); throw POSIXError(.EMFILE) }
                readers.append(ends[0])
                writers.append(ends[1])
                standard.append(ends[1])
            }
        }
        for fd in readers {
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { closeAll(); throw POSIXError(.EIO) }
        }
    }

    func closeWriters() {
        writers.forEach { _ = close($0) }
        writers = []
    }

    func closeAll() {
        closeWriters()
        if master >= 0 { _ = close(master) }
        readers.filter { $0 >= 0 && $0 != master }.forEach { _ = close($0) }
        readers = []
    }

    func pump(_ output: (Data, Bool) -> Void) {
        var fds = readers.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        if keyboard >= 0 && pending.isEmpty { fds.append(pollfd(fd: keyboard, events: Int16(POLLIN), revents: 0)) }
        if !pending.isEmpty { fds[0].events |= Int16(POLLOUT) }
        let count = nfds_t(fds.count)
        guard poll(&fds, count, 25) > 0 else { return }
        if fds.count > readers.count, fds.last?.revents != 0 {
            let n = read(keyboard, &buffer, buffer.count)
            if n > 0 { pending = Data(buffer.prefix(n)) }
            else if n == 0 { keyboard = -1; pending = Data([4]) }
        }
        if !pending.isEmpty {
            let n = pending.withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
            if n > 0 { pending.removeFirst(n) }
        }
        for i in readers.indices where fds[i].revents != 0 { _ = consume(i, output) }
    }

    /// Descendants may keep descriptors open. Never wait for them after the direct child exits.
    func drain(_ output: (Data, Bool) -> Void) {
        for i in readers.indices {
            for _ in 0..<128 { if !consume(i, output) { break } }
        }
    }

    private func consume(_ index: Int, _ output: (Data, Bool) -> Void) -> Bool {
        let fd = readers[index]
        guard fd >= 0 else { return false }
        let n = read(fd, &buffer, buffer.count)
        if n > 0 { output(Data(buffer.prefix(n)), index == 1); return true }
        if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) {
            if fd != master { _ = close(fd) }
            readers[index] = -1
        }
        return false
    }
}
