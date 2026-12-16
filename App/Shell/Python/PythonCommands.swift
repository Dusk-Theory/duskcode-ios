// What the app does for the `python3` command of the built-in shell. The interpreter itself is
// python3_ios.framework (scripts/python/python3_ios.c), which ios_system loads on first use;
// Packages/IOSSystem/NATIVE.md describes how it runs and what it can reach.
import Foundation

enum PythonCommands {
    /// User-installed packages (`pip install --user`, `PYTHONUSERBASE`): Library/Python, inside
    /// the app container but not in the workspace that Files shows.
    static var userBase: URL {
        URL.libraryDirectory.appending(path: "Python", directoryHint: .isDirectory)
    }

    /// Sets the environment Python commands start from. Called once while the shell sets up its
    /// baseline, so an `export` lasts one request only, as for every other variable.
    /// ios_system's initializeEnvironment() sets PYTHONHOME to Library for a-Shell's layout;
    /// the interpreter never reads it (the standard library always comes from the app bundle),
    /// so it is removed rather than left pointing at a writable folder.
    static func prepareEnvironment() {
        unsetenv("PYTHONHOME")
        unsetenv("PYTHONEXECUTABLE")
        setenv("PYTHONUSERBASE", userBase.path(percentEncoded: false), 1)
    }

    /// Raises KeyboardInterrupt in every running Python command. ios_kill() cancels a
    /// command's thread, which Python commands ignore: unwinding the interpreter's C frames
    /// would leave its locks held. Called with every ios_kill(); nothing happens before the
    /// first Python command has loaded the framework.
    static func interrupt() {
        guard let symbol = shimSymbol("python3_ios_interrupt") else { return }
        unsafeBitCast(symbol, to: (@convention(c) () -> Void).self)()
    }

    /// How many Python commands were abandoned in this process: still running 3 s after the
    /// interrupt, and left in the background. 0 before the first Python command.
    static func abandoned() -> Int {
        guard let symbol = shimSymbol("python3_ios_abandoned") else { return 0 }
        return Int(unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)())
    }

    /// How many of the abandoned commands still run: their thread has not ended. 0 before the
    /// first Python command.
    static func abandonedAlive() -> Int {
        guard let symbol = shimSymbol("python3_ios_abandoned_alive") else { return 0 }
        return Int(unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)())
    }

    /// How many Python commands are still waited for, none of them abandoned. Once a line
    /// has ended it is the middle stage of a pipeline that ios_system detached. 0 before the
    /// first Python command.
    static func running() -> Int {
        guard let symbol = shimSymbol("python3_ios_running") else { return 0 }
        return Int(unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)())
    }

    /// How long python3_ios.c waits after an interrupt before it abandons a command.
    private static let abandonAfter = DispatchTimeInterval.seconds(3)

    /// True when a Python command of a line still runs once the line is over (`stopped`:
    /// when it ended or was stopped). ios_system waits for every stage of a pipeline; should
    /// a Python command still run anyway, it is interrupted now and gets the shim's 3 s and
    /// `grace` to end. A command the shim abandoned since `abandoned` may yet end within
    /// `grace`; only one whose thread still runs then is left running.
    static func leftRunning(since abandoned: Int, stopped: DispatchTime, grace: DispatchTimeInterval) -> Bool {
        var deadline = stopped + grace
        if running() > 0 {
            interrupt()
            deadline = .now() + abandonAfter + grace
        }
        func settled() -> Bool {
            running() == 0 && (Self.abandoned() == abandoned || abandonedAlive() == 0)
        }
        while !settled(), DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        return !settled()
    }

    /// A function of python3_ios.framework, once ios_system has loaded it.
    private static func shimSymbol(_ name: String) -> UnsafeMutableRawPointer? {
        // RTLD_DEFAULT: search every loaded image.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }
}
