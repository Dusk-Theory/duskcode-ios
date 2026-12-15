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
        // RTLD_DEFAULT: search every loaded image.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "python3_ios_interrupt") else { return }
        unsafeBitCast(symbol, to: (@convention(c) () -> Void).self)()
    }
}
