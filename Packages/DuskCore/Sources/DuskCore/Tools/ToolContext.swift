// What a native tool may use while it runs: the chat's folders, what was read in the chat
// and the differ. Built by the engine for each call.
import Foundation

public struct ToolContext: Sendable {
    /// The chat the call belongs to.
    public let chat: Int64
    /// The folders file tools may touch; nil when the chat has neither a project nor a
    /// session folder.
    public let scope: FileScope?
    /// Files read in this chat: an edit or a write of an existing file needs one.
    public let reads: ReadLedger
    public let differ: any Differ
    public let now: @Sendable () -> Date

    public init(chat: Int64, scope: FileScope? = nil, reads: ReadLedger = ReadLedger(), differ: any Differ,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.chat = chat
        self.scope = scope
        self.reads = reads
        self.differ = differ
        self.now = now
    }

    /// The scope, or a failure for a chat without folders.
    public func folders() throws -> FileScope {
        guard let scope else {
            throw ToolFailure("this chat has no project and no folder; use the terminal or ask the user to attach a project")
        }
        return scope
    }

    /// Unix milliseconds.
    public var stamp: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }
}
