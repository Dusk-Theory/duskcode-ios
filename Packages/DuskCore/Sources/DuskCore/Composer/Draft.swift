// What the composer holds for one chat: the typed text and the long pastes kept aside as
// chips, and how they become the one message that is sent.
import Foundation

public struct Draft: Codable, Sendable, Equatable {
    /// A paste longer than this many characters becomes a chip instead of text in the field.
    public static let pasteThreshold = 1_500
    /// Most chips one draft keeps; a paste past it goes into the text.
    public static let maxPastes = 8
    /// Longest text a draft keeps, in UTF-8 bytes, so a stored draft stays small.
    public static let maxBytes = 512 * 1024

    public var text: String
    public var pastes: [String]

    public init(text: String = "", pastes: [String] = []) {
        self.text = text
        self.pastes = pastes
    }

    public var isEmpty: Bool { text.isBlank && pastes.allSatisfy(\.isBlank) }

    /// Whether `paste` should become a chip rather than text in the field.
    public func takesAsChip(_ paste: String) -> Bool {
        paste.count > Self.pasteThreshold && pastes.count < Self.maxPastes
    }

    /// The message to send: the text, then each paste in a fence the paste cannot close.
    public func flat() -> String {
        var parts = [text.trimmingCharacters(in: .whitespacesAndNewlines)]
        for paste in pastes where !paste.isBlank {
            let fence = String(repeating: "`", count: max(3, Self.longestRun(of: "`", in: paste) + 1))
            parts.append(fence + "\n" + paste.trimmingCharacters(in: .newlines) + "\n" + fence)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// This draft, then `later`'s text after a blank line and its pastes after these, as a
    /// message taken back into a box that holds text already. Pastes past `maxPastes` go
    /// into the text, fenced as they are sent, so none is lost.
    public func followed(by later: Draft) -> Draft {
        let text = [text, later.text].filter { !$0.isBlank }.joined(separator: "\n\n")
        let pastes = pastes + later.pastes
        guard pastes.count > Self.maxPastes else { return Draft(text: text, pastes: pastes) }
        let overflow = Draft(text: text, pastes: Array(pastes.dropFirst(Self.maxPastes)))
        return Draft(text: overflow.flat(), pastes: Array(pastes.prefix(Self.maxPastes)))
    }

    /// The draft cut to the storage limits: oversize text is dropped from the end, extra chips
    /// are dropped.
    public func bounded() -> Draft {
        var draft = self
        if draft.text.utf8.count > Self.maxBytes { draft.text = Self.prefix(draft.text, bytes: Self.maxBytes) }
        draft.pastes = Array(draft.pastes.prefix(Self.maxPastes)).map {
            $0.utf8.count > Self.maxBytes ? Self.prefix($0, bytes: Self.maxBytes) : $0
        }
        return draft
    }

    private static func longestRun(of character: Character, in text: String) -> Int {
        var longest = 0
        var run = 0
        for c in text {
            run = c == character ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    private static func prefix(_ text: String, bytes: Int) -> String {
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let size = text[index].utf8.count
            if used + size > bytes { break }
            used += size
            end = text.index(after: index)
        }
        return String(text[..<end])
    }
}

/// The drafts of every chat, as stored between launches (decision D13).
public struct Drafts: Codable, Sendable, Equatable {
    /// Most chats whose drafts are kept; the oldest edited go first.
    public static let maxChats = 64

    public private(set) var byChat: [Int64: Draft]
    /// Chats in the order their drafts were last edited, newest last.
    public private(set) var order: [Int64]

    public init() {
        byChat = [:]
        order = []
    }

    public subscript(chat: Int64) -> Draft {
        byChat[chat] ?? Draft()
    }

    /// Keep `draft` for `chat`; an empty one is forgotten.
    public mutating func set(_ draft: Draft, for chat: Int64) {
        order.removeAll { $0 == chat }
        guard !draft.isEmpty else {
            byChat[chat] = nil
            return
        }
        byChat[chat] = draft.bounded()
        order.append(chat)
        while order.count > Self.maxChats { byChat[order.removeFirst()] = nil }
    }
}
