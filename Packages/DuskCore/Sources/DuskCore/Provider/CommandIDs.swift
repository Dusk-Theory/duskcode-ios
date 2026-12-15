import Foundation

/// Process-unique `Command.id`s.
enum CommandIDs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: Int64 = 0

    static func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        last += 1
        return last
    }
}
