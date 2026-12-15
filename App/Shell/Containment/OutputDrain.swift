// The read ends of a command line's stdout and stderr pipes, each drained on its own thread so
// that a full 64 KiB pipe never blocks the command. The readers end at end of file, which
// comes once every write end is closed. Every command runs in the app process, so a write end
// can outlive the command line: a descriptor it copied (`os.dup(1)`), a thread that kept
// running. The shell then stops waiting at a deadline (`wait(until:)`), and the readers close
// their ends themselves, so no descriptor number is closed twice.
import Foundation

final class OutputDrain: @unchecked Sendable {
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var abandoned = false

    /// Start one reader per pipe; each owns and closes its descriptor.
    init(_ pipes: [(fd: Int32, stream: ShellRun.Stream)], into run: ShellRun) {
        for (fd, stream) in pipes {
            group.enter()
            Thread.detachNewThread { [self] in
                read(fd, into: run, as: stream)
                close(fd)
                group.leave()
            }
        }
    }

    /// Wait for end of file on every pipe. `deadline` is asked again every 100 ms; once it is
    /// past, the readers are abandoned with what they have read. True when the pipes drained.
    func wait(until deadline: () -> DispatchTime?) -> Bool {
        while group.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            guard let deadline = deadline(), DispatchTime.now() >= deadline else { continue }
            lock.withLock { abandoned = true }
            // A reader notices within one poll interval; its last chunk lands before we return.
            _ = group.wait(timeout: .now() + .seconds(1))
            return false
        }
        return true
    }

    private var isAbandoned: Bool { lock.withLock { abandoned } }

    private func read(_ fd: Int32, into run: ShellRun, as stream: ShellRun.Stream) {
        var buffer = [UInt8](repeating: 0, count: 16384)
        var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while !isAbandoned {
            let polled = poll(&ready, 1, 100)
            if polled == 0 || polled < 0 && errno == EINTR { continue }
            guard polled > 0 else { return }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                run.append(Data(buffer[0..<count]), to: stream)
            } else if count < 0, errno == EINTR {
                continue
            } else {
                return
            }
        }
    }
}
