// The commands typed into the terminal, for ↑/↓ recall, kept across launches (D19). Commands
// can hold secrets (a token in a curl header), so the file is written with complete file
// protection and excluded from backups, a command that starts with a space is never kept
// (the shell convention), the user can clear it, and it is never sent to the model or logged.
import Foundation

public struct CommandHistory: Equatable, Sendable {
    /// Most entries kept.
    public static let capacity = 500
    /// Longest entry kept, in characters; a longer command is not recorded.
    public static let entryLimit = 8192

    /// Oldest first.
    public private(set) var entries: [String]
    /// Position while recalling: an index into `entries`, nil at the draft.
    private var cursor: Int?
    /// The line being typed when recall started, given back past the newest entry.
    private var draft = ""

    public init(entries: [String] = []) {
        self.entries = Array(entries.filter(Self.keeps).suffix(Self.capacity))
    }

    /// Whether `command` would be recorded.
    public static func keeps(_ command: String) -> Bool {
        !command.isBlank && !command.hasPrefix(" ") && !command.hasPrefix("\t") && command.count <= entryLimit
    }

    /// Record a run command and end recall. Skips commands `keeps` refuses and a repeat of
    /// the newest entry.
    public mutating func record(_ command: String) {
        cursor = nil
        draft = ""
        guard Self.keeps(command), entries.last != command else { return }
        entries.append(command)
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    /// ↑: the entry before the one shown; `line` is what the prompt holds now. nil when
    /// there is nothing older.
    public mutating func previous(_ line: String) -> String? {
        guard !entries.isEmpty else { return nil }
        let next: Int
        if let cursor {
            guard cursor > 0 else { return nil }
            next = cursor - 1
        } else {
            draft = line
            next = entries.count - 1
        }
        cursor = next
        return entries[next]
    }

    /// ↓: the entry after the one shown, then the saved draft. nil when not recalling.
    public mutating func next() -> String? {
        guard let cursor else { return nil }
        if cursor + 1 < entries.count {
            self.cursor = cursor + 1
            return entries[cursor + 1]
        }
        self.cursor = nil
        return draft
    }

    /// Forget everything.
    public mutating func clear() {
        entries = []
        cursor = nil
        draft = ""
    }
}

/// Reads and writes the history file.
public struct CommandHistoryFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// The saved history; empty when the file is missing, unreadable or malformed.
    public func load() -> CommandHistory {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String].self, from: data) else { return CommandHistory() }
        return CommandHistory(entries: entries)
    }

    /// Replace the file: complete file protection, excluded from backups. An empty history
    /// removes the file.
    public func save(_ history: CommandHistory) throws {
        let manager = FileManager.default
        guard !history.entries.isEmpty else {
            if manager.fileExists(atPath: url.path(percentEncoded: false)) { try manager.removeItem(at: url) }
            return
        }
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(history.entries)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var file = url
        try file.setResourceValues(values)
    }
}
