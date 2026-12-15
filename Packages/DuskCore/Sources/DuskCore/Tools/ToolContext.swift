// What a native tool may use while it runs. Built by the engine for each call.
import Foundation

public struct ToolContext: Sendable {
    /// The chat the call belongs to.
    public let chat: Int64
    public let differ: any Differ
    public let now: @Sendable () -> Date

    public init(chat: Int64, differ: any Differ, now: @escaping @Sendable () -> Date = { Date() }) {
        self.chat = chat
        self.differ = differ
        self.now = now
    }

    /// Unix milliseconds.
    public var stamp: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }
}
