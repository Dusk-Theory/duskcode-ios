// Messages written while a turn runs, kept as the original keeps them: they wait above the
// box in order; when the turn ends they all go as one message, a blank line between them;
// Stop hands them back to an empty box; each can also go at once, interrupting the turn, be
// taken back into the box, or be dropped. A message keeps what the box held beside its text:
// the long pastes and the attached files.
import Foundation

public struct Outbox: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        /// The typed text and the pastes, as the box held them.
        public var draft: Draft
        public var attachments: [Attachment]

        public init(id: Int, draft: Draft, attachments: [Attachment] = []) {
            self.id = id
            self.draft = draft
            self.attachments = attachments
        }

        /// What the model gets: the text, then each paste fenced.
        public var message: String { draft.flat() }

        /// This item, then `later` after it: what the box holds when both go back into it.
        public func followed(by later: Item) -> Item {
            Item(id: id, draft: draft.followed(by: later.draft), attachments: attachments + later.attachments)
        }
    }

    /// One message ready to send.
    public struct Outgoing: Sendable, Equatable {
        public var text: String
        public var attachments: [Attachment]

        public init(text: String, attachments: [Attachment] = []) {
            self.text = text
            self.attachments = attachments
        }
    }

    public private(set) var items: [Item] = []
    private var next = 1

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    /// Queue what the box held at the end. False when it holds nothing to send.
    @discardableResult
    public mutating func enqueue(_ draft: Draft, attachments: [Attachment] = []) -> Bool {
        guard !draft.isEmpty || !attachments.isEmpty else { return false }
        items.append(Item(id: next, draft: draft, attachments: attachments))
        next += 1
        return true
    }

    /// Take a message out to edit, send or drop it.
    @discardableResult
    public mutating func remove(_ id: Int) -> Item? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    /// The newest message, taken out (Up over the empty box edits it).
    public mutating func popLast() -> Item? {
        items.popLast()
    }

    /// The turn ended: what waits goes as one message, a blank line between the parts. Files
    /// past `Attachment.perMessage` cannot ride along, so the messages that carry them wait
    /// for the next turn's end; the first always goes.
    public mutating func release() -> Outgoing? {
        var taken = 0
        var files = 0
        for item in items {
            guard taken == 0 || files + item.attachments.count <= Attachment.perMessage else { break }
            files += item.attachments.count
            taken += 1
        }
        guard taken > 0 else { return nil }
        let parts = items.prefix(taken)
        let text = parts.map(\.message).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let outgoing = Outgoing(text: text, attachments: parts.flatMap(\.attachments))
        items.removeFirst(taken)
        return outgoing
    }

    /// Every message taken out as one, oldest first, for the box (Stop gives them back).
    public mutating func drain() -> Item? {
        guard let first = items.first else { return nil }
        let all = items.dropFirst().reduce(first) { $0.followed(by: $1) }
        items.removeAll()
        return all
    }
}
