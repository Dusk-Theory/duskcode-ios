// One line of the log, what the Logs page filters by, and the text a user shares. The log
// stays on the device (D18): it leaves only as text the user shares, with keys hidden.
import Foundation

public enum LogLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case debug, info, warning, error, fault

    private var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warning: 2
        case .error: 3
        case .fault: 4
        }
    }

    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}

/// Where an entry comes from.
public enum LogCategory: String, Codable, Sendable, CaseIterable {
    /// The app's own work: launch, settings, the logging switch.
    case app
    /// A request to the engine that failed.
    case engine
    /// A turn that ended in an error.
    case turn
    /// Stored records: the database, integrity checks.
    case store
    /// Commands of the model and the shells.
    case shell
    /// An unclean exit or a crash, hang or resource report from the system.
    case crash
}

/// A line of the log file (JSON Lines). `message` is stored with its keys hidden.
public struct LogEntry: Codable, Sendable, Equatable {
    /// Unix milliseconds.
    public let time: Int64
    public let level: LogLevel
    public let category: LogCategory
    public let message: String

    public init(time: Int64, level: LogLevel, category: LogCategory, message: String) {
        self.time = time
        self.level = level
        self.category = category
        self.message = message
    }

    /// One line of shared text: time in UTC, level, category, message.
    public var line: String {
        let date = Date(timeIntervalSince1970: Double(time) / 1000)
        let stamp = date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        return "\(stamp) \(level.rawValue.uppercased()) [\(category.rawValue)] \(message)"
    }
}

/// What the Logs page shows: entries at or above `minimum`, of `category` when set, whose
/// line holds `query` (case and diacritics ignored).
public struct LogFilter: Sendable, Equatable {
    public var minimum: LogLevel
    public var category: LogCategory?
    public var query: String

    public init(minimum: LogLevel = .debug, category: LogCategory? = nil, query: String = "") {
        self.minimum = minimum
        self.category = category
        self.query = query
    }

    public func matches(_ entry: LogEntry) -> Bool {
        guard entry.level >= minimum, category == nil || entry.category == category else { return false }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || entry.message.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The shared text of the entries that match, oldest first. Masked again on the way
    /// out, so a line written before a masking rule existed does not leave with a key.
    public func text(_ entries: [LogEntry]) -> String {
        KeyMask.mask(entries.filter(matches).map(\.line).joined(separator: "\n"))
    }
}

/// Something that went wrong, as the engine reports it.
public struct Incident: Sendable, Equatable {
    public let level: LogLevel
    public let category: LogCategory
    public let message: String

    public init(_ level: LogLevel, _ category: LogCategory, _ message: String) {
        self.level = level
        self.category = category
        self.message = message
    }
}

/// Where the engine reports errors and failed turns (`Engine.Dependencies.incidents`).
/// Called on the engine's actor and must not block: the log writes later, in order.
public protocol IncidentSink: Sendable {
    func record(_ incident: Incident)
}
