// A real crash, told apart from the process simply being ended. iOS ends apps with SIGKILL
// (memory, the app switcher, Xcode), which nothing can catch and which is not a fault. A
// crash raises a catchable signal (a Swift trap is SIGTRAP, abort() is SIGABRT) or an
// uncaught Objective-C exception: the handler writes one byte to a file opened in advance
// (write(2) is async-signal-safe), puts the default action back and raises the signal again,
// so the system's own crash report is still made.
import Darwin
import Foundation

enum CrashFlag {
    static let url = AppLog.folder.appending(path: "crashed")

    /// The descriptor the handler writes to; opened before any handler can run.
    nonisolated(unsafe) private static var descriptor: Int32 = -1
    private static let signals = [SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGSYS, SIGTRAP]

    /// Whether the last session crashed; clears the flag. Call once at launch, before `arm`.
    static func takeCrashed() -> Bool {
        let crashed = ((try? Data(contentsOf: url)) ?? Data()).first == UInt8(ascii: "1")
        try? FileManager.default.removeItem(at: url)
        return crashed
    }

    /// Install the handlers for this session.
    static func arm() {
        guard descriptor < 0 else { return }
        try? FileManager.default.createDirectory(at: AppLog.folder, withIntermediateDirectories: true)
        descriptor = open(url.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { signal in
            CrashFlag.mark()
            Darwin.signal(signal, SIG_DFL)
            raise(signal)
        }
        action.sa_flags = SA_RESETHAND
        for signal in signals { sigaction(signal, &action, nil) }
        NSSetUncaughtExceptionHandler { _ in CrashFlag.mark() }
    }

    /// Async-signal-safe: one write to the open descriptor.
    private static func mark() {
        var one = UInt8(ascii: "1")
        _ = write(descriptor, &one, 1)
    }
}
