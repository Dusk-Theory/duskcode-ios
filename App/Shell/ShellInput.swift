// The keyboard of a command line typed at the terminal prompt: what the user types reaches
// the command's stdin, or its tty while a program reads the tty (less, ssh's password
// prompt; ios_system then calls it the active pager). Both are pipes made for this one
// request; every other request gets /dev/null instead and can never wait for input.
// The pipes exist from the start, so keys typed before the command starts wait in them.
// Writes go through one serial queue, so a command that stops reading never blocks the UI,
// and a write after the command ended fails with EPIPE instead of raising SIGPIPE.
import Foundation

final class ShellInput: @unchecked Sendable, Equatable {
    /// The read ends, for the shell to hand to ios_system.
    struct Files {
        let stdin: UnsafeMutablePointer<FILE>
        let tty: UnsafeMutablePointer<FILE>
    }

    private let lock = NSLock()
    private let writer = DispatchQueue(label: "dev.duskcode.shell-input", qos: .userInitiated)
    /// Write ends; -1 once closed.
    private var stdin: Int32 = -1
    private var tty: Int32 = -1
    private var files: Files?

    static func == (lhs: ShellInput, rhs: ShellInput) -> Bool { lhs === rhs }

    /// Make the pipes. When they cannot be made, `open()` is nil and the command gets
    /// /dev/null.
    init() {
        guard let input = Self.pipe() else { return }
        guard let terminal = Self.pipe() else {
            [input.read, input.write].forEach { Darwin.close($0) }
            return
        }
        guard let stdinFile = fdopen(input.read, "r"), let ttyFile = fdopen(terminal.read, "r") else {
            [input.read, input.write, terminal.read, terminal.write].forEach { Darwin.close($0) }
            return
        }
        stdin = input.write
        tty = terminal.write
        files = Files(stdin: stdinFile, tty: ttyFile)
    }

    /// A request that never ran still gives its descriptors back. Nothing else holds the
    /// input now, so no write is pending.
    deinit {
        if let files {
            fclose(files.stdin)
            fclose(files.tty)
        }
        for fd in [stdin, tty] where fd >= 0 { Darwin.close(fd) }
    }

    /// The read ends, for the shell to hand to ios_system before the command starts.
    func open() -> Files? {
        lock.withLock { files }
    }

    /// Send `bytes` to the command's stdin, or to its tty when `toTTY`. Dropped once the
    /// input has ended.
    func send(_ bytes: [UInt8], toTTY: Bool = false) {
        guard !bytes.isEmpty else { return }
        writer.async { [self] in
            let fd = lock.withLock { toTTY ? tty : stdin }
            guard fd >= 0 else { return }
            var offset = 0
            while offset < bytes.count {
                let count = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    return
                }
            }
        }
    }

    /// End of input (Ctrl-D on an empty line): the command reads EOF from stdin after what
    /// was already sent.
    func endOfInput() {
        writer.async { [self] in
            let fd = lock.withLock {
                defer { stdin = -1 }
                return stdin
            }
            if fd >= 0 { Darwin.close(fd) }
        }
    }

    /// Close everything; called by the shell after the request. The read ends go first, so
    /// a write still waiting on a full pipe returns with EPIPE.
    func close() {
        let opened = lock.withLock {
            defer { files = nil }
            return files
        }
        if let opened {
            fclose(opened.stdin)
            fclose(opened.tty)
        }
        writer.sync {
            let ends = lock.withLock {
                defer { stdin = -1; tty = -1 }
                return [stdin, tty]
            }
            for fd in ends where fd >= 0 { Darwin.close(fd) }
        }
    }

    private static func pipe() -> (read: Int32, write: Int32)? {
        var ends: [Int32] = [-1, -1]
        guard Darwin.pipe(&ends) == 0 else { return nil }
        // A write to a pipe nobody reads anymore must fail, not kill the app.
        _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)
        return (ends[0], ends[1])
    }
}
