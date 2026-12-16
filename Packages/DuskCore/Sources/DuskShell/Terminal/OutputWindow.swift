// The output of one command that its result keeps. A command is never stopped for printing
// too much: the terminal shows every byte as it streams, and the result keeps the first and
// the last part, bounded in memory (`capacity`). What the model reads is shorter still: an
// excerpt of head and tail with a marker for what was left out.
import Foundation

public struct OutputWindow: Sendable, Equatable {
    /// Most bytes kept: the first half of the output, and the last half of what follows.
    public let capacity: Int
    private var head = Data()
    private var tail = Data()
    /// Characters (UTF-8 lead bytes) dropped between head and tail.
    private var dropped = 0

    public init(capacity: Int = 1 << 20) {
        self.capacity = max(8, capacity)
    }

    /// Bytes kept, at most about `capacity`.
    public var keptBytes: Int { head.count + tail.count }

    public mutating func append(_ data: Data) {
        var data = data[...]
        let half = capacity / 2
        if head.count < half {
            let room = half - head.count
            head.append(data.prefix(room))
            data = data.dropFirst(room)
            // The head ends on a character boundary; the rest of a split character opens
            // the tail.
            if head.count == half, let cut = Self.boundary(in: head, before: head.count), cut < head.count {
                tail.append(head[cut...])
                head.removeSubrange(cut...)
            }
        }
        guard !data.isEmpty else { return }
        tail.append(data)
        // Trimmed in batches, so appending stays linear.
        guard tail.count > capacity - head.count + half else { return }
        var cut = tail.count - (capacity - head.count)
        while cut < tail.count, Self.isContinuation(tail[tail.startIndex + cut]) { cut += 1 }
        dropped += tail.prefix(cut).reduce(0) { $0 + (Self.isContinuation($1) ? 0 : 1) }
        tail.removeFirst(cut)
    }

    /// Everything kept, with `marker(n)` where n characters were dropped.
    public func text(marker: (Int) -> String) -> String {
        dropped == 0 ? String(decoding: head + tail, as: UTF8.self)
            : String(decoding: head, as: UTF8.self) + marker(dropped) + String(decoding: tail, as: UTF8.self)
    }

    /// At most about `limit` characters: all of it when it fits, else its first and last
    /// `limit / 2` characters around `marker(n)`, n the characters left out.
    public func excerpt(limit: Int, marker: (Int) -> String) -> String {
        let limit = max(2, limit)
        let first: String
        let last: String
        var omitted = dropped
        if dropped == 0 {
            let all = String(decoding: head + tail, as: UTF8.self)
            guard all.count > limit else { return all }
            first = all
            last = all
            omitted = all.count - limit / 2 * 2
        } else {
            first = String(decoding: head, as: UTF8.self)
            last = String(decoding: tail, as: UTF8.self)
            omitted += max(0, first.count - limit / 2) + max(0, last.count - limit / 2)
        }
        return String(first.prefix(limit / 2)) + marker(omitted) + String(last.suffix(limit / 2))
    }

    private static func isContinuation(_ byte: UInt8) -> Bool { byte & 0xC0 == 0x80 }

    /// The start of the character that `end` falls in, or `end` when it starts one.
    private static func boundary(in data: Data, before end: Int) -> Int? {
        var index = end
        while index > 0, index > end - 4 {
            let byte = data[data.startIndex + index - 1]
            if !isContinuation(byte) {
                // A lead byte: is its character complete before `end`?
                let length = byte < 0x80 ? 1 : byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : 2
                return index - 1 + length <= end ? end : index - 1
            }
            index -= 1
        }
        return end
    }
}
