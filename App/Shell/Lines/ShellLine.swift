// A line that runs on a thread of its own, in an ios_system session of its own: a background
// job, or the model's foreground command, which the user can send to the background while it
// runs (`detach`, then `adopt`). ios_system keeps the session in a thread-local that the
// line's commands inherit, so each line's commands know their own streams and a stop reaches
// only them (`IOSSystemShell.stopLine`), its environment and folder are its own, and the
// process' working directory is shared, as in a-Shell (Packages/IOSSystem/NATIVE.md).
import DuskCore
import Foundation
import os

/// An ios_system session id: a C string that lives as long as the process, as ios_system
/// keys sessions by its address.
struct SessionID: @unchecked Sendable, Equatable {
    let pointer: UnsafeRawPointer
}

final class ShellLine: BackgroundLine, @unchecked Sendable {
    /// The line's ios_system session.
    let session: SessionID

    private let lock = NSLock()
    private let settled = DispatchSemaphore(value: 0)
    private var run: ShellRun?
    private var output: ShellOutput?
    private var background: Bool
    private var done: (@Sendable (JobEnd) -> Void)?
    private var timer: DispatchWorkItem?

    /// `session` from `borrow`; a `background` line has no one waiting in the foreground.
    init(session: SessionID, background: Bool) {
        self.session = session
        self.background = background
    }

    /// Run `body` with `run` on a new thread; its result ends the line.
    func start(_ run: ShellRun, _ body: @escaping @Sendable (ShellRun) -> ShellOutput) {
        lock.withLock { self.run = run }
        Self.lines.withLock { $0.append(Entry(line: self)) }
        let thread = Thread { [self] in
            end(body(run), giveBack: true)
        }
        // dash and the commands it runs inline go deep; a dispatch thread has 512 KiB.
        thread.stackSize = 8 << 20
        thread.name = "dev.duskcode.line"
        thread.start()
    }

    /// Stop the line `seconds` from now, instead of any earlier limit.
    func limit(seconds: Int) {
        let item = DispatchWorkItem { [weak self] in self?.lock.withLock { self?.run }?.stop(.timeout) }
        lock.withLock {
            timer?.cancel()
            timer = item
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(max(1, seconds)), execute: item)
    }

    /// For the foreground: the line's result, or nil once it went to the background.
    func wait() -> ShellOutput? {
        settled.wait()
        return lock.withLock { background ? nil : output }
    }

    /// Send the line to the background unless it has ended; false when it has.
    func detach() -> Bool {
        let detached = lock.withLock {
            guard output == nil, !background else { return false }
            background = true
            return true
        }
        if detached { settled.signal() }
        return detached
    }

    /// Its command cannot be stopped (`ShellRun`'s watchdog): the line ends now with what it
    /// printed, and its session is never lent again.
    func abandon() {
        guard let run = lock.withLock({ run }) else { return }
        end(run.output(status: 0, elapsed: 0), giveBack: false)
    }

    // MARK: BackgroundLine

    func adopt(output tap: @escaping @Sendable (Data, Bool) -> Void, done: @escaping @Sendable (JobEnd) -> Void) {
        let (run, ended) = lock.withLock {
            self.done = done
            return (self.run, output)
        }
        run?.divert { data, stream in tap(data, stream == .stderr) }
        if let ended, let run { done(Self.end(of: ended, run)) }
    }

    func cancel() {
        lock.withLock { run }?.stop(.cancelled)
    }

    // MARK: Ending

    private func end(_ result: ShellOutput, giveBack: Bool) {
        let ended = lock.withLock { () -> (done: (@Sendable (JobEnd) -> Void)?, background: Bool, run: ShellRun?)? in
            guard output == nil else { return nil }
            output = result
            timer?.cancel()
            return (done, background, run)
        }
        guard let ended else { return }
        Self.lines.withLock { $0.removeAll { $0.line === self } }
        if giveBack { Self.giveBack(session) }
        if !ended.background {
            settled.signal()
        } else if let done = ended.done, let run = ended.run {
            done(Self.end(of: result, run))
        }
    }

    private static func end(of output: ShellOutput, _ run: ShellRun) -> JobEnd {
        switch run.reason {
        case .timeout: .timedOut
        case .cancelled: .cancelled
        case nil: output.code.map(JobEnd.exited) ?? .failed(output.text)
        }
    }

    // MARK: Shared

    private struct Entry: @unchecked Sendable {
        let line: ShellLine
    }

    /// Lines running on threads of their own, oldest first.
    private static let lines = OSAllocatedUnfairLock(initialState: [Entry]())

    /// How many lines run on threads of their own now.
    static var running: Int { lines.withLock { $0.count } }

    /// The session of the newest line running in the background, whose folder the process
    /// goes back to after a foreground request; nil when none runs.
    static var backgroundSession: SessionID? {
        lines.withLock { $0.last { $0.line.isBackground }?.line.session }
    }

    private var isBackground: Bool { lock.withLock { background } }

    /// Session ids of ended lines, lent to the next ones: ios_system never frees a session.
    private static let pool = OSAllocatedUnfairLock(initialState: (free: [SessionID](), made: 0))

    static func borrow() -> SessionID {
        if let id = pool.withLock({ $0.free.popLast() }) { return id }
        let number = pool.withLock {
            $0.made += 1
            return $0.made
        }
        let name = Array("duskcode-line-\(number)".utf8CString)
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: name.count)
        buffer.initialize(from: name, count: name.count)
        return SessionID(pointer: UnsafeRawPointer(buffer))
    }

    static func giveBack(_ session: SessionID) {
        pool.withLock { $0.free.append(session) }
    }
}
