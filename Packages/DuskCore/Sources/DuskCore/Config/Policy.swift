import Foundation

/// Per-chat context policy. `turns`: 0 = all, -1 = none, n = last n exchanges.
/// `threshold`: 0 = off, otherwise 50...95 percent of the window. See databases/projects.rs.
public struct Policy: Codable, Sendable, Equatable {
    public var turns: Int
    public var threshold: Int
    public var note: String

    public init(turns: Int = 0, threshold: Int = 85, note: String = "") {
        self.turns = turns
        self.threshold = threshold
        self.note = note
    }

    public static let `default` = Policy()
}
