// What a command of the built-in shell can change for the whole app process and the next
// request would inherit: the environment, the file mode mask and the C locale. ios_system
// runs every command in this process, so `export`, `VAR=value cmd`, `umask` or a command's
// setlocale() would otherwise reach every later command. IOSSystemShell captures the state
// once after setting up ios_system and restores it before each request.
import Foundation

struct ProcessBaseline: Sendable {
    /// NAME → VALUE of every variable, as NUL-terminated bytes: a command can set names and
    /// values that are not UTF-8, and those must be removed exactly too.
    private let environment: [[CChar]: [CChar]]
    private let mask: mode_t
    private let locale: String?

    /// The current state of the process.
    static func capture() -> ProcessBaseline {
        let mask = umask(0o022) // umask() can only be read by setting it
        umask(mask)
        return ProcessBaseline(environment: currentEnvironment(), mask: mask,
                               locale: setlocale(LC_ALL, nil).map { String(cString: $0) })
    }

    /// Put the process back to the captured state: variables added since are unset, changed
    /// or removed ones get their captured value again.
    func restore() {
        let current = Self.currentEnvironment()
        for name in current.keys where environment[name] == nil {
            unsetenv(name)
        }
        for (name, value) in environment where current[name] != value {
            setenv(name, value, 1)
        }
        umask(mask)
        if let locale { setlocale(LC_ALL, locale) }
    }

    private static func currentEnvironment() -> [[CChar]: [CChar]] {
        var variables: [[CChar]: [CChar]] = [:]
        var entry = environ
        while let pointer = entry.pointee {
            let bytes = Array(UnsafeBufferPointer(start: pointer, count: strlen(pointer)))
            // An entry without "=" cannot be set or unset by name; libc never makes one.
            if let equals = bytes.firstIndex(of: CChar(UInt8(ascii: "="))), equals > 0 {
                variables[Array(bytes[..<equals]) + [0]] = Array(bytes[(equals + 1)...]) + [0]
            }
            entry += 1
        }
        return variables
    }
}
