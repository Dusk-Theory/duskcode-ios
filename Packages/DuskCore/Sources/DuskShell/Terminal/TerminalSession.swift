// The scrollback of the terminal screen: one block per command (prompt, command, output as
// it streams, how it ended), from the user or from the agent, capped at `scrollback`
// lines like the desktop terminal of the original. Output is kept as parsed `AnsiLine`s,
// never as raw bytes, so nothing the screen draws can carry an escape sequence.
import Foundation

/// One command in the scrollback, or a note without a command.
public struct TerminalBlock: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Typed in the terminal or run from a code block.
        case user
        /// Requested by the model.
        case agent
        /// Text from the terminal itself (completion candidates, hints); no prompt.
        case note
    }

    public enum Status: Equatable, Sendable {
        case running
        /// Waiting on something outside the shell (a-Shell, the user); the text says what.
        case waiting(String)
        /// Ended with an exit code.
        case exited(Int32)
        /// Stopped by the user.
        case stopped
        /// Ended without an exit code (time limit, output limit, could not start).
        case failed
    }

    public let id: Int
    public let source: Source
    /// Name of the shell as the user sees it ("iOS", "a-Shell").
    public let environment: String
    /// Working folder relative to the workspace; "" is the workspace (`~`).
    public let folder: String
    public let command: String
    public internal(set) var lines: [AnsiLine] = []
    /// The unfinished last line of streamed output.
    public internal(set) var tail = AnsiLine()
    public internal(set) var status: Status
    /// Lines were dropped from the front of this block to keep the scrollback cap.
    public internal(set) var trimmed = false

    public var isRunning: Bool {
        switch status {
        case .running, .waiting: true
        default: false
        }
    }

    /// Lines this block takes in the scrollback: the prompt line (none for a note), the
    /// output and the unfinished line.
    var lineCount: Int { (source == .note ? 0 : 1) + lines.count + (tail.isEmpty ? 0 : 1) }
}

/// The blocks of the terminal screen, oldest first. A value type: the app keeps one and
/// redraws when `revision` changes.
public struct TerminalSession: Sendable {
    /// Most lines kept, as `HISTORY` in the original's desktop terminal.
    public static let scrollback = 5000

    public private(set) var blocks: [TerminalBlock] = []
    /// Bumped on every change.
    public private(set) var revision = 0
    private var parsers: [Int: AnsiParser] = [:]
    /// Raw text streamed into running blocks, to tell what the final result adds.
    private var received: [Int: Data] = [:]
    private var nextID = 1
    private var lines = 0
    private let limit: Int

    public init(limit: Int = TerminalSession.scrollback) {
        self.limit = max(1, limit)
    }

    /// Lines in the scrollback.
    public var lineCount: Int { lines }

    public func block(_ id: Int) -> TerminalBlock? { blocks.first { $0.id == id } }

    /// Start a block for `command`; returns its id.
    @discardableResult
    public mutating func begin(_ command: String, source: TerminalBlock.Source, environment: String,
                               folder: String, status: TerminalBlock.Status = .running) -> Int {
        let id = nextID
        nextID += 1
        let block = TerminalBlock(id: id, source: source, environment: environment, folder: folder,
                                  command: AnsiParser.plain(command), status: status)
        blocks.append(block)
        parsers[id] = AnsiParser()
        received[id] = Data()
        lines += block.lineCount
        changed()
        return id
    }

    /// A block of text without a prompt.
    public mutating func note(_ text: String) {
        let id = begin("", source: .note, environment: "", folder: "")
        append(text, to: id)
        finish(id, status: .exited(0))
    }

    /// Streamed output of a running block.
    public mutating func append(_ data: Data, to id: Int) {
        guard let index = index(id), var parser = parsers[id] else { return }
        received[id, default: Data()].append(data)
        let finished = parser.feed(data)
        parsers[id] = parser
        update(index) { block in
            block.lines += finished
            block.tail = parser.current
        }
    }

    /// Text output of a running block (a result that was not streamed).
    public mutating func append(_ text: String, to id: Int) {
        guard let index = index(id), var parser = parsers[id] else { return }
        let finished = parser.feed(text)
        parsers[id] = parser
        update(index) { block in
            block.lines += finished
            block.tail = parser.current
        }
    }

    /// Change what a running block waits for.
    public mutating func mark(_ id: Int, _ status: TerminalBlock.Status) {
        guard let index = index(id), blocks[index].isRunning else { return }
        update(index) { $0.status = status }
    }

    /// End a block. `final` is the whole result text: whatever it adds to the streamed
    /// output (a time-limit note, or all of it when nothing streamed) is appended first.
    public mutating func finish(_ id: Int, status: TerminalBlock.Status, final: String = "") {
        guard index(id) != nil else { return }
        let extra = Self.remainder(final, after: String(decoding: received[id] ?? Data(), as: UTF8.self))
        if !extra.isEmpty {
            // Start the added text on its own line.
            let tailed = !(block(id)?.tail.isEmpty ?? true) && !extra.hasPrefix("\n")
            append(tailed ? "\n" + extra : extra, to: id)
        }
        // Appending may have trimmed older blocks: look the block up again.
        guard let index = index(id) else { return }
        var parser = parsers[id] ?? AnsiParser()
        let last = parser.finish()
        parsers[id] = nil
        received[id] = nil
        update(index) { block in
            if let last { block.lines.append(last) }
            block.tail = AnsiLine()
            block.status = status
        }
    }

    /// Drop every finished block; running ones stay.
    public mutating func clear() {
        blocks.removeAll { !$0.isRunning }
        lines = blocks.reduce(0) { $0 + $1.lineCount }
        changed()
    }

    /// What `final` adds to `streamed`: the result text often wraps the streamed output in
    /// a note before ("Timed out\n…") or after ("…\n[Output limit reached]"), or cuts it.
    static func remainder(_ final: String, after streamed: String) -> String {
        guard !streamed.isEmpty else { return final }
        if final == streamed { return "" }
        if final.hasSuffix(streamed) {
            var note = String(final.dropLast(streamed.count))
            while note.hasSuffix("\n") { note.removeLast() }
            return note
        }
        let common = zip(final.unicodeScalars, streamed.unicodeScalars).prefix { $0 == $1 }.count
        return String(String.UnicodeScalarView(final.unicodeScalars.dropFirst(common)))
    }

    // MARK: Bookkeeping

    private func index(_ id: Int) -> Int? { blocks.lastIndex { $0.id == id } }

    private mutating func update(_ index: Int, _ change: (inout TerminalBlock) -> Void) {
        lines -= blocks[index].lineCount
        change(&blocks[index])
        lines += blocks[index].lineCount
        trim()
        changed()
    }

    /// Drop the oldest lines until the scrollback fits: output from the front of the oldest
    /// block, then the block itself once it is empty and finished.
    private mutating func trim() {
        var first = 0
        while lines > limit, first < blocks.count {
            let excess = lines - limit
            if !blocks[first].lines.isEmpty {
                let count = min(excess, blocks[first].lines.count)
                blocks[first].lines.removeFirst(count)
                blocks[first].trimmed = true
                lines -= count
            } else if !blocks[first].isRunning {
                lines -= blocks[first].lineCount
                blocks.remove(at: first)
            } else {
                first += 1
            }
        }
    }

    private mutating func changed() { revision &+= 1 }
}
