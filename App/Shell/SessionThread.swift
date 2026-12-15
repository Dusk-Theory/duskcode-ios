// A thread that enters the ios_system session once and then runs short calls in it.
// ios_system keeps the current session in a thread-local, so ios_kill() and
// ios_activePager() see the running command only on a thread that switched to that session;
// a call from the main thread or a dispatch queue finds no session and does nothing.
// Switching also resets the session's streams, so it must happen once, while no command
// runs: the owner creates this thread from its command queue.
import Foundation

final class SessionThread: @unchecked Sendable {
    private let condition = NSCondition()
    private var jobs: [() -> Void] = []

    /// Start the thread and wait until it ran `enter` (ios_switchSession).
    init(name: String, enter: @escaping @Sendable () -> Void) {
        let entered = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            enter()
            entered.signal()
            while true {
                condition.lock()
                while jobs.isEmpty { condition.wait() }
                let job = jobs.removeFirst()
                condition.unlock()
                job()
            }
        }
        thread.name = name
        thread.start()
        entered.wait()
    }

    func async(_ job: @escaping @Sendable () -> Void) {
        condition.lock()
        jobs.append(job)
        condition.signal()
        condition.unlock()
    }

    /// Run `job` there and wait for its result; the jobs are short ios_system queries.
    func sync<T: Sendable>(_ job: @escaping @Sendable () -> T) -> T {
        let done = DispatchSemaphore(value: 0)
        let result = Box<T>()
        async {
            result.value = job()
            done.signal()
        }
        done.wait()
        // Set before the signal, read after the wait.
        return result.value!
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }
}
