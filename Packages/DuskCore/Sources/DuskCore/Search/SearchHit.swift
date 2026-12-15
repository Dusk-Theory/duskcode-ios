// A message found by the search across chats (`Engine.search`) and the caps of that search
// (D15): what the user and the model said, saved chats only, newest first.
import Foundation

public struct SearchHit: Sendable, Equatable, Identifiable {
    public let chat: Int64
    /// The chat's title as stored; "" for an untitled chat.
    public let title: String
    public let message: Int64
    /// "user" or "assistant".
    public let role: String
    /// One line around the first match (`TextFold.snippet`).
    public let snippet: String
    /// Unix milliseconds; nil when unknown.
    public let created: Int64?

    public var id: Int64 { message }

    public init(chat: Int64, title: String, message: Int64, role: String, snippet: String, created: Int64?) {
        self.chat = chat
        self.title = title
        self.message = message
        self.role = role
        self.snippet = snippet
        self.created = created
    }

    /// Shorter queries find nothing: two characters still cover short Russian words (D15).
    public static let minQuery = 2
    /// Longer queries are refused (`dusk.too_large`).
    public static let maxQuery = 200
    /// Hits returned at most.
    public static let limit = 50
}
