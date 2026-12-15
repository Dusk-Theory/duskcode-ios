// Messages typed while a turn runs: they wait in order, editable, and the first goes out
// when the turn ends.
import Foundation

public struct Outbox: Codable, Sendable, Equatable {
    /// Most messages that can wait in one chat.
    public static let capacity = 20

    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        public var text: String
    }

    public private(set) var items: [Item] = []
    private var next = 1

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    /// Queue `text` at the end. False when it is blank or the queue is full.
    @discardableResult
    public mutating func enqueue(_ text: String) -> Bool {
        guard !text.isBlank, items.count < Self.capacity else { return false }
        items.append(Item(id: next, text: text))
        next += 1
        return true
    }

    /// The first message, taken out of the queue.
    public mutating func pop() -> Item? {
        items.isEmpty ? nil : items.removeFirst()
    }

    /// Take a message out to edit or drop it.
    @discardableResult
    public mutating func remove(_ id: Int) -> Item? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    /// The newest message, taken out (Up over the empty composer edits it).
    public mutating func popLast() -> Item? {
        items.popLast()
    }

    /// Move a message to the front, to go first.
    public mutating func promote(_ id: Int) {
        guard let item = remove(id) else { return }
        items.insert(item, at: 0)
    }
}
