// The answer to a request of the built-in shell, and the requests still waiting for its
// queue. Normally the queue answers when the command line ends; when a stopped command keeps
// its thread (`ShellRun`'s watchdog), `IOSSystemShell` answers the request and the waiting
// ones itself, and whatever the queue does later reaches no one.
import Foundation

/// The answer to one request, given once: by the queue when the line ends, or by the
/// watchdog when its command never returns.
final class ShellReply: @unchecked Sendable {
    let taint: ShellTaint
    let events: ShellEvents
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ShellOutput, Error>?

    init(taint: ShellTaint, events: @escaping ShellEvents) {
        self.taint = taint
        self.events = events
    }

    func attach(_ continuation: CheckedContinuation<ShellOutput, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func resume(_ result: Result<ShellOutput, Error>) {
        let pending = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result)
    }
}

/// Requests whose turn on the queue has not come yet.
final class WaitingReplies: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [ObjectIdentifier: ShellReply] = [:]

    func add(_ reply: ShellReply) {
        lock.withLock { replies[ObjectIdentifier(reply)] = reply }
    }

    /// True when `reply` was still waiting; it is not any more.
    func remove(_ reply: ShellReply) -> Bool {
        lock.withLock { replies.removeValue(forKey: ObjectIdentifier(reply)) != nil }
    }

    /// Every waiting request of a shell with `taint`; they wait no more.
    func removeAll(sharing taint: ShellTaint) -> [ShellReply] {
        lock.withLock {
            let matching = replies.filter { $0.value.taint === taint }
            for key in matching.keys { replies.removeValue(forKey: key) }
            return Array(matching.values)
        }
    }
}
