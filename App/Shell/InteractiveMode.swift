// Full-screen programs tell the terminal that they handle the keyboard themselves. ios_system
// calls startInteractive() when it starts a program it knows to be one (vim, less, ssh, scp,
// sftp, man, …), and programs such as sftp or dash call stopInteractive() and
// storeInteractive() as they switch; ios_system finds the three by name with dlsym() in the
// main executable (ios_system.m, ios_startInteractive). They run on the command's thread,
// so they only flip a flag that the terminal reads when a key arrives: while it is set, keys
// go to the program raw instead of through the line editor.
import Foundation

enum InteractiveMode {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var on = false

    /// A program asked for raw keys.
    static var isOn: Bool { lock.withLock { on } }

    /// Set by the hooks below; reset by the shell before and after each request, so a flag
    /// left by one run never reaches the next.
    static func set(_ value: Bool) {
        lock.withLock { on = value }
    }
}

@_cdecl("startInteractive")
public func startInteractive() {
    InteractiveMode.set(true)
}

@_cdecl("stopInteractive")
public func stopInteractive() {
    InteractiveMode.set(false)
}

/// 1 while a program has the raw keyboard, for a command that restores the mode it found.
@_cdecl("storeInteractive")
public func storeInteractive() -> Int32 {
    InteractiveMode.isOn ? 1 : 0
}
